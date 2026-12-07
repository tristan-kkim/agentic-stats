//
//  Agents.swift
//  Stats (Agents module)
//
//  Overview for machines that run many coding agents at once (Orca, Claude
//  Code, Codex, node builds, VMs). Menu bar: CPU · memory pressure · agent
//  count, plus an IO cell that only appears while the disk is slow. Values
//  turn orange/red on overload (load average, swap, disk wait).
//

import Cocoa
import Kit

internal struct AgentsThresholds {
    // critical when load1 > factor x cores, warning above 75% of that
    var loadFactor: Double
    // disk wait in milliseconds per operation: warning at x, critical at 2x
    var diskLatency: Double
    
    static var current: AgentsThresholds {
        AgentsThresholds(
            loadFactor: Double(Store.shared.string(key: "Agents_loadFactor", defaultValue: "2")) ?? 2,
            diskLatency: Double(Store.shared.int(key: "Agents_diskLatency", defaultValue: 50))
        )
    }
}

internal struct AgentsLevels {
    var cpu: PulseLevel = .normal
    var memory: PulseLevel = .normal
    var disk: PulseLevel = .normal
    var messages: [(PulseLevel, String)] = []
    
    static func evaluate(_ v: Agents_t, latency: Double, thresholds t: AgentsThresholds) -> AgentsLevels {
        var l = AgentsLevels()
        let cores = Double(max(v.cores, 1))
        let load = v.load.first ?? 0
        
        if load > cores * t.loadFactor {
            l.cpu = .critical
            l.messages.append((.critical, String(format: "Load %.1f > %.0f (%.1f× %d cores)", load, cores * t.loadFactor, t.loadFactor, v.cores)))
        } else if load > cores * t.loadFactor * 0.75 {
            l.cpu = .warning
            l.messages.append((.warning, String(format: "Load %.1f is close to %.0f", load, cores * t.loadFactor)))
        }
        
        if v.pressureLevel >= 4 {
            l.memory = .critical
            l.messages.append((.critical, "Memory pressure is critical"))
        } else if v.swapOutsPerSec > 0 {
            l.memory = .critical
            l.messages.append((.critical, "Swapping out to disk now"))
        } else if v.pressureLevel >= 2 {
            l.memory = .warning
            l.messages.append((.warning, "Memory pressure is elevated"))
        } else if v.swapUsed > 0 {
            l.memory = .warning
            l.messages.append((.warning, "Swap in use: \(Units(bytes: Int64(v.swapUsed)).getReadableMemory())"))
        }
        
        if latency >= t.diskLatency * 2 && v.diskBusy >= 1 {
            l.disk = .critical
            l.messages.append((.critical, String(format: "Disk wait %.0f ms per operation", latency)))
        } else if latency >= t.diskLatency && v.diskBusy >= 1 {
            l.disk = .warning
            l.messages.append((.warning, String(format: "Disk wait %.0f ms per operation", latency)))
        }
        
        return l
    }
}

public class Agents: Module {
    private let popupView: AgentsPopup
    private let settingsView: AgentsSettings
    
    private var reader: AgentsReader? = nil
    private var latency: Double = 0
    
    // trend for the macOS widget: one point every 15 s, last 10 minutes
    private var history: [AgentsSnapshotPoint] = []
    private var historyGroups: [String] = []
    private static let historyStep: TimeInterval = 15
    private static let historyLength: Int = 40
    
    private var systemWidgetsUpdatesState: Bool {
        self.userDefaults?.bool(forKey: "systemWidgetsUpdates_state") ?? false
    }
    
    public override var overviewIntervals: [Int] { [2, 3, 5, 10] }
    public override var defaultUpdateInterval: Int { 3 }
    public override func applyUpdateInterval(_ value: Int) {
        super.applyUpdateInterval(value)
        self.reader?.setInterval(value)
    }
    
    public init() {
        self.popupView = AgentsPopup(.agents)
        self.settingsView = AgentsSettings(.agents)
        
        super.init(
            moduleType: .agents,
            popup: self.popupView,
            settings: self.settingsView,
            configName: "Agents"
        )
        guard self.available else { return }
        
        self.reader = AgentsReader(.agents) { [weak self] value in
            self?.callback(value)
        }
        
        self.settingsView.setInterval = { [weak self] value in
            self?.reader?.setInterval(value)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(self.settingsChanged), name: .agentsSettingsChanged, object: nil)
        
        self.setReaders([self.reader])
    }
    
    @objc private func settingsChanged(_ notification: Notification) {
        let reload = notification.userInfo?["reload"] as? Bool ?? false
        DispatchQueue.global(qos: .utility).async { [weak self] in
            if reload {
                self?.reader?.reloadRules()
            }
            self?.reader?.read()
        }
    }
    
    private func callback(_ raw: Agents_t?) {
        guard let value = raw, self.enabled else { return }
        
        // smooth disk wait so a single slow sample does not flash the menu bar
        self.latency = self.latency == 0 ? value.diskLatency : self.latency * 0.5 + value.diskLatency * 0.5
        let levels = AgentsLevels.evaluate(value, latency: self.latency, thresholds: AgentsThresholds.current)
        
        self.popupView.callback(value, levels: levels, latency: self.latency)
        
        var cells: [PulseCell] = [
            PulseCell(caption: "CPU", value: "\(Int((value.cpu * 100).rounded()))%", level: levels.cpu),
            PulseCell(caption: "MEM", value: "\(value.pressure)%", level: levels.memory),
            PulseCell(caption: "AG", value: "\(value.agentInstances)")
        ]
        if levels.disk != .normal {
            cells.append(PulseCell(caption: "IO", value: "\(Int(self.latency.rounded()))ms", level: levels.disk))
        }
        
        self.menuBar.widgets.filter { $0.isActive }.forEach { (w: SWidget) in
            switch w.item {
            case let widget as PulseWidget: widget.setCells(cells)
            default: break
            }
        }
        
        self.updateWidgetSnapshot(value, levels: levels)
    }
    
    private func updateWidgetSnapshot(_ value: Agents_t, levels: AgentsLevels) {
        let now = Date()
        let names = value.groups.map { $0.name }
        if names != self.historyGroups {
            self.history = []
            self.historyGroups = names
        }
        if let last = self.history.last, now.timeIntervalSince(last.time) < Agents.historyStep {
            // keep the slot, but track the peak so short spikes stay visible
            let i = self.history.count - 1
            self.history[i].cpu = max(self.history[i].cpu, value.cpu)
            self.history[i].pressure = max(self.history[i].pressure, value.pressure)
            self.history[i].groups = zip(self.history[i].groups, value.groups).map { max($0, $1.cpu) }
        } else {
            self.history.append(AgentsSnapshotPoint(time: now, cpu: value.cpu, pressure: value.pressure, groups: value.groups.map { $0.cpu }))
            if self.history.count > Agents.historyLength {
                self.history.removeFirst(self.history.count - Agents.historyLength)
            }
        }
        
        guard self.systemWidgetsUpdatesState else { return }
        
        var snapshot = AgentsSnapshot()
        snapshot.time = now
        snapshot.cpu = value.cpu
        snapshot.load = value.load.first ?? 0
        snapshot.cores = value.cores
        snapshot.pressure = value.pressure
        snapshot.swapUsed = value.swapUsed
        snapshot.diskLatency = self.latency
        snapshot.agentInstances = value.agentInstances
        snapshot.cpuLevel = levels.cpu.rawValue
        snapshot.memoryLevel = levels.memory.rawValue
        snapshot.diskLevel = levels.disk.rawValue
        snapshot.groups = value.groups.map {
            AgentsSnapshotGroup(
                name: $0.name, cpu: $0.cpu, memory: $0.memory, processes: $0.processes, instances: $0.instances, counted: $0.counted,
                heaviest: $0.heaviest, heaviestCPU: $0.heaviestCPU, heaviestMemory: $0.heaviestMemory
            )
        }
        snapshot.top = value.top.prefix(3).map {
            AgentsSnapshotProcess(name: $0.name, group: $0.group, cpu: $0.cpu, memory: $0.memory)
        }
        snapshot.history = self.history
        
        SystemWidgetUpdates.shared.update(snapshot, key: AgentsSnapshot.key, kinds: [AgentsSnapshot.kind], defaults: self.userDefaults)
    }
}
