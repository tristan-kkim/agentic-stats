//
//  agents.swift
//  Kit
//
//  Snapshot the Agents module writes to the shared widget defaults and the
//  macOS widget reads back. Kept in Kit so both sides decode the same type.
//

import Foundation

public struct AgentsSnapshotGroup: Codable, Equatable {
    public var name: String
    public var cpu: Double // share of the whole machine, 0...1
    public var memory: UInt64
    public var processes: Int
    public var instances: Int
    public var counted: Bool
    // the process using the most CPU in this group (optional: older snapshots lack it)
    public var heaviest: String?
    public var heaviestCPU: Double?
    public var heaviestMemory: UInt64?
    
    public init(name: String, cpu: Double, memory: UInt64, processes: Int, instances: Int, counted: Bool,
                heaviest: String? = nil, heaviestCPU: Double? = nil, heaviestMemory: UInt64? = nil) {
        self.name = name
        self.cpu = cpu
        self.memory = memory
        self.processes = processes
        self.instances = instances
        self.counted = counted
        self.heaviest = heaviest
        self.heaviestCPU = heaviestCPU
        self.heaviestMemory = heaviestMemory
    }
}

public struct AgentsSnapshotProcess: Codable, Equatable {
    public var name: String
    public var group: String
    public var cpu: Double
    public var memory: UInt64
    
    public init(name: String, group: String, cpu: Double, memory: UInt64) {
        self.name = name
        self.group = group
        self.cpu = cpu
        self.memory = memory
    }
}

public struct AgentsSnapshotPoint: Codable, Equatable {
    public var time: Date
    public var cpu: Double
    public var pressure: Int
    public var groups: [Double] // CPU share per group, same order as `AgentsSnapshot.groups`
    
    public init(time: Date, cpu: Double, pressure: Int, groups: [Double]) {
        self.time = time
        self.cpu = cpu
        self.pressure = pressure
        self.groups = groups
    }
}

public struct AgentsSnapshot: Codable, Equatable {
    public static let key = "Agents@Snapshot"
    public static let kind = "AgentsWidget"
    
    public var time: Date = Date()
    public var cpu: Double = 0
    public var load: Double = 0
    public var cores: Int = 1
    public var pressure: Int = 0
    public var swapUsed: UInt64 = 0
    public var diskLatency: Double = 0
    public var agentInstances: Int = 0
    // 0 normal, 1 warning, 2 critical
    public var cpuLevel: Int = 0
    public var memoryLevel: Int = 0
    public var diskLevel: Int = 0
    
    public var groups: [AgentsSnapshotGroup] = []
    public var top: [AgentsSnapshotProcess] = []
    public var history: [AgentsSnapshotPoint] = []
    
    public init() {}
}
