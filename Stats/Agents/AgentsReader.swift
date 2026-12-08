//
//  AgentsReader.swift
//  Stats (Agents module)
//
//  One reader collects everything the Agents module shows:
//   - per-group CPU and memory of the user's processes (no `ps`/`top` spawns:
//     proc_listallpids + proc_pidinfo + proc_pid_rusage, ~5 ms for 500 processes)
//   - system pressure: CPU, load average, memory pressure, swap, disk wait
//

import Cocoa
import Kit
import IOKit

public struct AgentGroup_t: Codable, Equatable {
    public var name: String
    public var cpu: Double = 0 // share of the whole machine, 0...1
    public var memory: UInt64 = 0 // physical footprint, bytes
    public var processes: Int = 0
    public var instances: Int = 0
    public var counted: Bool = false // the group has `count` patterns
    public var agent: Bool = false
    public var heaviest: String? = nil // process with the most CPU in this group
    public var heaviestCPU: Double = 0
    public var heaviestMemory: UInt64 = 0
}

public struct AgentProcess_t: Codable, Equatable {
    public var pid: Int32
    public var name: String
    public var group: String
    public var cpu: Double // share of the whole machine, 0...1
    public var memory: UInt64
}

public struct Agents_t: Codable {
    public var groups: [AgentGroup_t] = []
    public var top: [AgentProcess_t] = []
    public var agentInstances: Int = 0
    
    public var cores: Int = 1
    public var cpu: Double = 0 // 0...1
    public var load: [Double] = [0, 0, 0]
    
    public var memoryTotal: UInt64 = 0
    public var memoryUsed: UInt64 = 0
    public var pressure: Int = 0 // kern.memorystatus_level based, 0...100
    public var pressureLevel: Int = 1 // 1 normal, 2 warning, 4 critical
    public var swapUsed: UInt64 = 0
    public var swapOutsPerSec: Double = 0
    
    public var diskBusy: Double = 0 // worst disk: time spent on I/O / wall time
    public var diskLatency: Double = 0 // worst disk: milliseconds per operation
    public var diskRead: Double = 0 // bytes per second, all disks
    public var diskWrite: Double = 0
    public var diskFree: UInt64 = 0 // boot volume
    public var diskTotal: UInt64 = 0
    
    public var rulesError: String? = nil
}

private struct ProcSample {
    var start: UInt64
    var cpuTime: UInt64 // nanoseconds
}

private struct ProcInfo {
    var pid: Int32
    var ppid: Int32
    var name: String
    var lower: String
    var own: Int?
    var cpu: Double
    var memory: UInt64
}

private struct DiskSample {
    var time: UInt64 // ns spent on reads + writes
    var ops: UInt64
    var read: UInt64
    var write: UInt64
}

internal class AgentsReader: Reader<Agents_t> {
    private var matcher: AgentMatcher = AgentMatcher(AgentRules.defaults)
    private var rulesError: String? = nil
    private let lock = NSLock()
    
    private var timebase: (numer: UInt64, denom: UInt64) = (1, 1)
    private let host: mach_port_t = mach_host_self()
    private let cores: Int = ProcessInfo.processInfo.activeProcessorCount
    private let uid: uid_t = getuid()
    
    private var lastSampleTime: UInt64 = 0
    private var procSamples: [Int32: ProcSample] = [:]
    private var names: [Int32: (start: UInt64, name: String)] = [:]
    private var lastCPUTicks: [UInt32]? = nil
    private var lastSwapOuts: UInt64? = nil
    private var diskSamples: [UInt64: DiskSample] = [:]
    private var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    
    override func setup() {
        var tb = mach_timebase_info_data_t()
        if mach_timebase_info(&tb) == KERN_SUCCESS && tb.denom != 0 {
            self.timebase = (UInt64(tb.numer), UInt64(tb.denom))
        }
        self.defaultInterval = 3
        self.reloadRules()
    }
    
    public func reloadRules() {
        let result = AgentRules.load()
        self.lock.lock()
        self.matcher = AgentMatcher(result.rules)
        self.rulesError = result.error
        self.lock.unlock()
    }
    
    override func read() {
        self.lock.lock()
        let matcher = self.matcher
        let rulesError = self.rulesError
        self.lock.unlock()
        
        let now = mach_absolute_time() * self.timebase.numer / self.timebase.denom
        let elapsed = self.lastSampleTime == 0 ? 0 : Double(now &- self.lastSampleTime)
        self.lastSampleTime = now
        
        var value = Agents_t()
        value.cores = self.cores
        value.rulesError = rulesError
        self.readProcesses(matcher, elapsed: elapsed, into: &value)
        self.readCPU(into: &value)
        self.readMemory(elapsed: elapsed, into: &value)
        self.readDisks(elapsed: elapsed, into: &value)
        
        self.callback(value)
    }
    
    // MARK: - processes
    
    private func readProcesses(_ matcher: AgentMatcher, elapsed: Double, into value: inout Agents_t) {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 128)
        let listed = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        guard listed > 0 else { return }
        
        var procs: [Int32: ProcInfo] = [:]
        procs.reserveCapacity(listed)
        var samples: [Int32: ProcSample] = [:]
        samples.reserveCapacity(listed)
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let machine = Double(self.cores)
        
        for i in 0..<min(listed, pids.count) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            
            var bsd = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize, bsd.pbi_uid == self.uid else { continue }
            
            var usage = rusage_info_v2()
            let rc = withUnsafeMutablePointer(to: &usage) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard rc == 0 else { continue }
            
            let start = UInt64(bsd.pbi_start_tvsec) &* 1_000_000 &+ UInt64(bsd.pbi_start_tvusec)
            let name = self.name(pid: pid, start: start, bsd: bsd)
            let cpuTime = (usage.ri_user_time &+ usage.ri_system_time) &* self.timebase.numer / self.timebase.denom
            
            var cpu: Double = 0
            if elapsed > 0, let prev = self.procSamples[pid], prev.start == start, cpuTime >= prev.cpuTime {
                cpu = Double(cpuTime - prev.cpuTime) / elapsed / machine
            }
            samples[pid] = ProcSample(start: start, cpuTime: cpuTime)
            
            let lower = name.lowercased()
            procs[pid] = ProcInfo(
                pid: pid,
                ppid: Int32(bsd.pbi_ppid),
                name: name,
                lower: lower,
                own: matcher.group(of: lower),
                cpu: min(max(cpu, 0), 1),
                memory: usage.ri_phys_footprint
            )
        }
        self.procSamples = samples
        self.names = self.names.filter { samples[$0.key]?.start == $0.value.start }
        
        // resolve groups: a process keeps its own group unless that group yields
        // (or it has none) and an ancestor belongs to a group that owns children
        let rules = matcher.rules
        var resolved: [Int32: Int] = [:]
        func resolve(_ pid: Int32) -> Int? {
            if let r = resolved[pid] { return r < 0 ? nil : r }
            guard let p = procs[pid] else { return nil }
            var result: Int? = nil
            if let own = p.own, !rules[own].yield {
                result = own
            } else {
                var parent = p.ppid
                var depth = 0
                while parent > 1, depth < 64, let pp = procs[parent] {
                    if let g = pp.own, rules[g].children, !rules[g].yield {
                        result = g
                        break
                    }
                    parent = pp.ppid
                    depth += 1
                }
                if result == nil, let own = p.own {
                    result = own
                } else if result == nil {
                    // processes under a yielding group with children (npm -> tsc)
                    var parent = p.ppid
                    var depth = 0
                    while parent > 1, depth < 64, let pp = procs[parent] {
                        if let g = pp.own, rules[g].children {
                            result = g
                            break
                        }
                        parent = pp.ppid
                        depth += 1
                    }
                }
            }
            resolved[pid] = result ?? -1
            return result
        }
        
        var groups: [AgentGroup_t] = rules.map { AgentGroup_t(name: $0.name, counted: !$0.count.isEmpty, agent: $0.agent) }
        var other = AgentGroup_t(name: localizedString("Other"))
        var top: [AgentProcess_t] = []
        
        for p in procs.values {
            let g = resolve(p.pid)
            if let g {
                groups[g].cpu += p.cpu
                groups[g].memory += p.memory
                groups[g].processes += 1
                if groups[g].heaviest == nil || p.cpu > groups[g].heaviestCPU {
                    groups[g].heaviest = p.name
                    groups[g].heaviestCPU = p.cpu
                    groups[g].heaviestMemory = p.memory
                }
                // count an instance unless its parent is an instance of the same group
                if p.own == g, matcher.isInstance(p.lower, group: g) {
                    let parentIsInstance = procs[p.ppid].map { $0.own == g && matcher.isInstance($0.lower, group: g) } ?? false
                    if !parentIsInstance {
                        groups[g].instances += 1
                    }
                }
            } else {
                other.cpu += p.cpu
                other.memory += p.memory
                other.processes += 1
                if other.heaviest == nil || p.cpu > other.heaviestCPU {
                    other.heaviest = p.name
                    other.heaviestCPU = p.cpu
                    other.heaviestMemory = p.memory
                }
            }
            if p.cpu >= 0.005 {
                top.append(AgentProcess_t(pid: p.pid, name: p.name, group: g.map { rules[$0].name } ?? other.name, cpu: p.cpu, memory: p.memory))
            }
        }
        
        value.agentInstances = groups.filter { $0.agent }.reduce(0) { $0 + $1.instances }
        value.groups = groups + [other]
        value.top = Array(top.sorted { $0.cpu > $1.cpu }.prefix(5))
    }
    
    private func name(pid: Int32, start: UInt64, bsd: proc_bsdinfo) -> String {
        if let cached = self.names[pid], cached.start == start {
            return cached.name
        }
        var name = ""
        let len = proc_pidpath(pid, &self.pathBuffer, UInt32(self.pathBuffer.count))
        if len > 0 {
            let path = String(cString: self.pathBuffer)
            name = (path as NSString).lastPathComponent
        }
        if name.isEmpty {
            var info = bsd
            name = withUnsafeBytes(of: &info.pbi_name) { raw in
                String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
            }
            if name.isEmpty {
                name = withUnsafeBytes(of: &info.pbi_comm) { raw in
                    String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
                }
            }
        }
        self.names[pid] = (start, name)
        return name
    }
    
    // MARK: - cpu
    
    private func readCPU(into value: inout Agents_t) {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            value.load = loads
        }
        
        var info = host_cpu_load_info()
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(self.host, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return }
        
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        if let last = self.lastCPUTicks {
            let d = zip(ticks, last).map { Double($0 &- $1) }
            let total = d.reduce(0, +)
            if total > 0 {
                value.cpu = min(max((d[0] + d[1] + d[3]) / total, 0), 1)
            }
        }
        self.lastCPUTicks = ticks
    }
    
    // MARK: - memory
    
    private func readMemory(elapsed: Double, into value: inout Agents_t) {
        value.memoryTotal = ProcessInfo.processInfo.physicalMemory
        
        var stats = vm_statistics64()
        var count = UInt32(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result: kern_return_t = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(self.host, HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let app = UInt64(stats.internal_page_count) &- min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
            value.memoryUsed = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
            
            let swapOuts = UInt64(stats.swapouts)
            if let last = self.lastSwapOuts, elapsed > 0, swapOuts >= last {
                value.swapOutsPerSec = Double(swapOuts - last) / (elapsed / 1_000_000_000)
            }
            self.lastSwapOuts = swapOuts
        }
        
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0, (0...100).contains(level) {
            value.pressure = 100 - Int(level)
        }
        var pressureLevel: Int32 = 0
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureLevel, &size, nil, 0) == 0 {
            value.pressureLevel = Int(pressureLevel)
        }
        var swap = xsw_usage()
        size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            value.swapUsed = swap.xsu_used
        }
    }
    
    // MARK: - disks
    
    private func readDisks(elapsed: Double, into value: inout Agents_t) {
        var fs = statfs()
        if statfs("/", &fs) == 0 {
            value.diskFree = UInt64(fs.f_bavail) * UInt64(fs.f_bsize)
            value.diskTotal = UInt64(fs.f_blocks) * UInt64(fs.f_bsize)
        }
        
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == kIOReturnSuccess else { return }
        defer { IOObjectRelease(iterator) }
        
        var samples: [UInt64: DiskSample] = [:]
        var read: Double = 0
        var write: Double = 0
        var busy: Double = 0
        var latency: Double = 0
        
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(driver, &id)
            guard let property = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString, kCFAllocatorDefault, 0),
                  let stats = property.takeRetainedValue() as? [String: Any] else { continue }
            
            func number(_ key: String) -> UInt64 { (stats[key] as? NSNumber)?.uint64Value ?? 0 }
            let sample = DiskSample(
                time: number("Total Time (Read)") &+ number("Total Time (Write)"),
                ops: number("Operations (Read)") &+ number("Operations (Write)"),
                read: number("Bytes (Read)"),
                write: number("Bytes (Write)")
            )
            samples[id] = sample
            
            guard elapsed > 0, let prev = self.diskSamples[id],
                  sample.time >= prev.time, sample.ops >= prev.ops, sample.read >= prev.read, sample.write >= prev.write else { continue }
            let seconds = elapsed / 1_000_000_000
            read += Double(sample.read - prev.read) / seconds
            write += Double(sample.write - prev.write) / seconds
            let dt = Double(sample.time - prev.time)
            busy = max(busy, dt / elapsed)
            let ops = sample.ops - prev.ops
            if ops > 0 {
                latency = max(latency, dt / Double(ops) / 1_000_000)
            }
        }
        self.diskSamples = samples
        
        value.diskRead = read
        value.diskWrite = write
        value.diskBusy = busy
        value.diskLatency = latency
    }
}
