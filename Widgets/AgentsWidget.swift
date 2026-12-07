//
//  AgentsWidget.swift
//  WidgetsExtension
//
//  Agentic Stats: per-group CPU and memory (Claude, Codex, Orca, builds, VMs,
//  browsers), instance counts, the heaviest processes and a 10 minute trend.
//  Small: pressure, CPU trend and the 3 busiest agent groups.
//  Medium: adds every group with its count, CPU and memory.
//  Large: adds load/IO, the per-group trend chart and each group's heaviest process.
//

import SwiftUI
import WidgetKit
import Charts
import Kit

private let palette: [Color] = [.orange, .teal, .purple, .green, .blue, .pink, .yellow, .brown, .indigo, .mint]

private func groupColor(_ index: Int, count: Int) -> Color {
    index == count - 1 ? Color.secondary : palette[index % palette.count]
}

private func levelColor(_ level: Int) -> Color {
    switch level {
    case 2: return .red
    case 1: return .orange
    default: return .primary
    }
}

private func percent(_ value: Double) -> String {
    let p = value * 100
    if p > 0 && p < 1 { return "<1%" }
    return "\(Int(p.rounded()))%"
}

private func memory(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_073_741_824
    if gb >= 10 { return String(format: "%.0fG", gb) }
    if gb >= 1 { return String(format: "%.1fG", gb) }
    return String(format: "%.0fM", Double(bytes) / 1_048_576)
}

public struct Agents_entry: TimelineEntry {
    public var date: Date = Date()
    public var value: AgentsSnapshot? = nil
    public var stale: Bool = false
    
    public static var preview: Agents_entry {
        var s = AgentsSnapshot()
        s.cpu = 0.62
        s.load = 9.4
        s.cores = 4
        s.pressure = 34
        s.diskLatency = 42
        s.agentInstances = 7
        s.cpuLevel = 2
        s.groups = [
            AgentsSnapshotGroup(name: "Claude", cpu: 0.21, memory: 5_400_000_000, processes: 64, instances: 5, counted: true, heaviest: "claude", heaviestCPU: 0.06, heaviestMemory: 650_000_000),
            AgentsSnapshotGroup(name: "Codex", cpu: 0.08, memory: 2_100_000_000, processes: 18, instances: 2, counted: true, heaviest: "codex", heaviestCPU: 0.03, heaviestMemory: 400_000_000),
            AgentsSnapshotGroup(name: "Orca", cpu: 0.14, memory: 6_600_000_000, processes: 30, instances: 1, counted: true, heaviest: "Orca Helper",
                                heaviestCPU: 0.09, heaviestMemory: 900_000_000),
            AgentsSnapshotGroup(name: "Node/Build", cpu: 0.06, memory: 1_500_000_000, processes: 9, instances: 0, counted: false, heaviest: "node", heaviestCPU: 0.04, heaviestMemory: 300_000_000),
            AgentsSnapshotGroup(name: "VM", cpu: 0.05, memory: 4_200_000_000, processes: 11, instances: 1, counted: true, heaviest: "VBoxHeadless",
                                heaviestCPU: 0.04, heaviestMemory: 3_900_000_000),
            AgentsSnapshotGroup(name: "Browser", cpu: 0.01, memory: 800_000_000, processes: 21, instances: 1, counted: true, heaviest: "Google Chrome Helper",
                                heaviestCPU: 0.01, heaviestMemory: 200_000_000),
            AgentsSnapshotGroup(name: "Other", cpu: 0.07, memory: 2_600_000_000, processes: 380, instances: 0, counted: false, heaviest: "WindowServer", heaviestCPU: 0.03, heaviestMemory: 300_000_000)
        ]
        s.top = [
            AgentsSnapshotProcess(name: "Orca Helper (Renderer)", group: "Orca", cpu: 0.09, memory: 900_000_000),
            AgentsSnapshotProcess(name: "claude.exe", group: "Claude", cpu: 0.06, memory: 650_000_000),
            AgentsSnapshotProcess(name: "node", group: "Claude", cpu: 0.04, memory: 300_000_000)
        ]
        let now = Date()
        s.history = (0..<40).map { i in
            let t = Double(i)
            return AgentsSnapshotPoint(
                time: now.addingTimeInterval(Double(i - 40) * 15),
                cpu: 0.45 + 0.2 * sin(t / 5),
                pressure: 30,
                groups: [0.15 + 0.06 * sin(t / 4), 0.07, 0.12 + 0.03 * cos(t / 6), 0.04 + 0.04 * max(0, sin(t / 3)), 0.05, 0.01, 0.06]
            )
        }
        return Agents_entry(value: s)
    }
}

public struct AgentsProvider: TimelineProvider {
    public typealias Entry = Agents_entry
    
    private let userDefaults: UserDefaults? = UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")
    
    public func placeholder(in context: Context) -> Agents_entry {
        Agents_entry.preview
    }
    
    public func getSnapshot(in context: Context, completion: @escaping (Agents_entry) -> Void) {
        completion(context.isPreview ? Agents_entry.preview : self.read())
    }
    
    public func getTimeline(in context: Context, completion: @escaping (Timeline<Agents_entry>) -> Void) {
        self.userDefaults?.set(Date().timeIntervalSince1970, forKey: AgentsSnapshot.kind)
        // the app reloads the timeline when data changes; refresh anyway after a minute
        completion(Timeline(entries: [self.read()], policy: .after(Date().addingTimeInterval(60))))
    }
    
    private func read() -> Agents_entry {
        var entry = Agents_entry()
        if let raw = self.userDefaults?.data(forKey: AgentsSnapshot.key), let value = try? JSONDecoder().decode(AgentsSnapshot.self, from: raw) {
            entry.value = value
            entry.stale = Date().timeIntervalSince(value.time) > 120
        }
        return entry
    }
}

private struct PressureRow: View {
    let s: AgentsSnapshot
    var compact: Bool = false
    
    var body: some View {
        HStack(spacing: self.compact ? 6 : 12) {
            self.cell("CPU", percent(self.s.cpu), self.s.cpuLevel)
            self.cell("MEM", "\(self.s.pressure)%", self.s.memoryLevel)
            if !self.compact {
                self.cell("LOAD", String(format: "%.1f", self.s.load), self.s.cpuLevel)
                self.cell("IO", String(format: "%.0fms", self.s.diskLatency), self.s.diskLevel)
            }
            Spacer(minLength: 0)
            self.cell("AG", "\(self.s.agentInstances)", 0)
        }
    }
    
    private func cell(_ caption: String, _ value: String, _ level: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(caption).font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: self.compact ? 15 : 17, weight: .semibold).monospacedDigit()).foregroundStyle(levelColor(level))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

private struct GroupLine: View {
    let group: AgentsSnapshotGroup
    let color: Color
    let total: Double
    var showMemory: Bool = true
    var showCount: Bool = true
    var showHeaviest: Bool = false
    var showBar: Bool = true
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            self.line
            if self.showHeaviest, let name = self.group.heaviest, self.group.processes > 0 {
                HStack(spacing: 4) {
                    Text("↳ \(name)").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    Text(percent(self.group.heaviestCPU ?? 0)).monospacedDigit()
                    if let m = self.group.heaviestMemory {
                        Text(memory(m)).monospacedDigit().frame(width: 36, alignment: .trailing)
                    }
                }
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
                .padding(.leading, 11)
            }
        }
        .opacity(self.group.processes > 0 ? 1 : 0.4)
    }
    
    private var line: some View {
        HStack(spacing: 5) {
            Circle().fill(self.color).frame(width: 6, height: 6)
            Text(self.group.name).font(.system(size: 11, weight: .medium)).lineLimit(1).layoutPriority(1)
            if self.showCount {
                Text(self.group.counted && self.group.instances > 0 ? "×\(self.group.instances)" : "\(self.group.processes)p")
                    .font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 2)
            if self.showBar {
                self.bar
            }
            Text(percent(self.group.cpu)).font(.system(size: 11).monospacedDigit()).frame(width: 32, alignment: .trailing)
            if self.showMemory {
                Text(memory(self.group.memory)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
            }
        }
    }
    
    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(self.color).frame(width: max(2, geo.size.width * min(1, self.total > 0 ? self.group.cpu / self.total : 0)))
            }
        }
        .frame(width: 28, height: 4)
    }
}

private struct CPUSparkline: View {
    let history: [AgentsSnapshotPoint]
    
    var body: some View {
        Chart {
            ForEach(Array(self.history.enumerated()), id: \.offset) { item in
                AreaMark(x: .value("t", item.element.time), y: .value("cpu", item.element.cpu * 100))
                    .foregroundStyle(Color.accentColor.opacity(0.25))
                LineMark(x: .value("t", item.element.time), y: .value("cpu", item.element.cpu * 100))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

private struct GroupTrend: View {
    let s: AgentsSnapshot
    
    var body: some View {
        Chart {
            ForEach(Array(self.s.groups.enumerated()), id: \.offset) { g in
                ForEach(Array(self.s.history.enumerated()), id: \.offset) { p in
                    if g.offset < p.element.groups.count {
                        LineMark(
                            x: .value("t", p.element.time),
                            y: .value("cpu", p.element.groups[g.offset] * 100),
                            series: .value("group", g.element.name)
                        )
                        .foregroundStyle(groupColor(g.offset, count: self.s.groups.count))
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text("\(Int(v))%").font(.system(size: 8))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
    }
}

private struct AgentsWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Agents_entry
    
    var body: some View {
        if let s = self.entry.value {
            switch self.family {
            case .systemSmall: self.small(s)
            case .systemLarge: self.large(s)
            default: self.medium(s)
            }
        } else {
            VStack(spacing: 4) {
                Text("Agentic Stats").font(.headline)
                Text("Turn on macOS widgets in the app settings").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }
    
    // groups with processes, busiest first; "Other" (always last) is left out
    private func ranked(_ s: AgentsSnapshot) -> [(Int, AgentsSnapshotGroup)] {
        s.groups.enumerated().filter { $0.offset < s.groups.count - 1 && $0.element.processes > 0 }.sorted { $0.element.cpu > $1.element.cpu }.map { ($0.offset, $0.element) }
    }
    
    private func header(_ s: AgentsSnapshot) -> some View {
        HStack {
            Text("Agents").font(.system(size: 11, weight: .semibold))
            Spacer()
            Text(self.entry.stale ? "stale" : s.time.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9)).foregroundStyle(self.entry.stale ? Color.orange : Color.secondary)
        }
    }
    
    private func small(_ s: AgentsSnapshot) -> some View {
        let total = s.groups.reduce(0) { $0 + $1.cpu }
        return VStack(alignment: .leading, spacing: 5) {
            PressureRow(s: s, compact: true)
            CPUSparkline(history: s.history).frame(height: 22)
            ForEach(self.ranked(s).prefix(3), id: \.0) { item in
                GroupLine(group: item.1, color: groupColor(item.0, count: s.groups.count), total: total, showMemory: false, showBar: false)
            }
            Spacer(minLength: 0)
        }
    }
    
    private func medium(_ s: AgentsSnapshot) -> some View {
        let total = s.groups.reduce(0) { $0 + $1.cpu }
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                PressureRow(s: s, compact: true)
                CPUSparkline(history: s.history).frame(maxHeight: .infinity)
                if let p = s.top.first {
                    Text("\(p.name) \(percent(p.cpu))").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 108)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(s.groups.enumerated()), id: \.offset) { item in
                    GroupLine(group: item.element, color: groupColor(item.offset, count: s.groups.count), total: total, showMemory: true, showCount: true, showBar: false)
                }
                Spacer(minLength: 0)
            }
        }
    }
    
    private func large(_ s: AgentsSnapshot) -> some View {
        let total = s.groups.reduce(0) { $0 + $1.cpu }
        return VStack(alignment: .leading, spacing: 6) {
            self.header(s)
            PressureRow(s: s)
            GroupTrend(s: s).frame(height: 72)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(s.groups.enumerated()), id: \.offset) { item in
                    GroupLine(group: item.element, color: groupColor(item.offset, count: s.groups.count), total: total, showHeaviest: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

@available(macOS 14.0, *)
public struct AgentsWidget: Widget {
    public init() {}
    
    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: AgentsSnapshot.kind, provider: AgentsProvider()) { entry in
            AgentsWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    Color.clear
                }
        }
        .configurationDisplayName("Agents")
        .description("CPU, memory and instances per agent group, with a 10 minute trend")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
