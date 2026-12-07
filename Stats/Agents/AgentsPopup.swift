//
//  AgentsPopup.swift
//  Stats (Agents module)
//
//  Dense overview: three pressure tiles (CPU, memory, disk), active alerts,
//  a per-group table (instances, processes, CPU, memory) and the busiest
//  processes. Uses system colours only, so it follows light and dark mode.
//

import Cocoa
import Kit

private let groupPalette: [NSColor] = [.systemOrange, .systemTeal, .systemPurple, .systemGreen, .systemBlue, .systemPink, .systemYellow, .systemBrown, .systemIndigo, .systemMint]

private func label(_ text: String = "", size: CGFloat = 11, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, align: NSTextAlignment = .left, mono: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.alignment = align
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    field.translatesAutoresizingMaskIntoConstraints = false
    return field
}

private func percent(_ value: Double) -> String {
    let p = value * 100
    if p > 0 && p < 1 { return "<1%" }
    return "\(Int(p.rounded()))%"
}

private func memory(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_073_741_824
    if gb >= 10 { return String(format: "%.0f GB", gb) }
    if gb >= 1 { return String(format: "%.1f GB", gb) }
    return String(format: "%.0f MB", Double(bytes) / 1_048_576)
}

private func speed(_ bytesPerSecond: Double) -> String {
    let mb = bytesPerSecond / 1_048_576
    if mb >= 10 { return String(format: "%.0f", mb) }
    if mb >= 0.1 { return String(format: "%.1f", mb) }
    return "0"
}

/// Rounded background that follows the current appearance.
private class TileView: NSView {
    override var wantsUpdateLayer: Bool { true }
    
    init() {
        super.init(frame: .zero)
        self.wantsLayer = true
        self.layer?.cornerRadius = 6
        self.translatesAutoresizingMaskIntoConstraints = false
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func updateLayer() {
        self.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
    }
}

private class PressureTile: TileView {
    let caption = label("", size: 9, weight: .semibold, color: .secondaryLabelColor)
    let value = label("–", size: 17, weight: .semibold, mono: true)
    let line1 = label("", size: 10, color: .secondaryLabelColor, mono: true)
    let line2 = label("", size: 10, color: .secondaryLabelColor, mono: true)
    
    init(_ title: String) {
        super.init()
        self.caption.stringValue = title.uppercased()
        let stack = NSStackView(views: [self.caption, self.value, self.line1, self.line2])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 7),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor, constant: -5),
            stack.topAnchor.constraint(equalTo: self.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -6)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func set(_ value: String, level: PulseLevel, _ l1: String, _ l2: String) {
        self.value.stringValue = value
        self.value.textColor = level == .normal ? .labelColor : level.color
        self.line1.stringValue = l1
        self.line2.stringValue = l2
    }
}

/// Small horizontal bar for a 0...1 share.
private class ShareBar: NSView {
    var color: NSColor = .controlAccentColor
    var share: Double = 0 {
        didSet { if oldValue != self.share { self.needsDisplay = true } }
    }
    
    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: self.bounds, xRadius: 2, yRadius: 2)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.25).setFill()
        track.fill()
        let w = max(0, min(1, self.share)) * self.bounds.width
        guard w > 0.5 else { return }
        let bar = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(w, 3), height: self.bounds.height), xRadius: 2, yRadius: 2)
        self.color.setFill()
        bar.fill()
    }
}

private class GroupRow: NSView {
    let dot = NSView()
    let name = label("", size: 11, weight: .medium)
    let count = label("", size: 10, color: .secondaryLabelColor, align: .right, mono: true)
    let bar = ShareBar()
    let cpu = label("", size: 11, align: .right, mono: true)
    let mem = label("", size: 11, color: .secondaryLabelColor, align: .right, mono: true)
    
    init(color: NSColor) {
        super.init(frame: .zero)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.dot.wantsLayer = true
        self.dot.layer?.cornerRadius = 3.5
        self.dot.layer?.backgroundColor = color.cgColor
        self.dot.translatesAutoresizingMaskIntoConstraints = false
        self.bar.color = color
        self.bar.translatesAutoresizingMaskIntoConstraints = false
        [self.dot, self.name, self.count, self.bar, self.cpu, self.mem].forEach { self.addSubview($0) }
        self.name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        NSLayoutConstraint.activate([
            self.heightAnchor.constraint(equalToConstant: 20),
            self.dot.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 2),
            self.dot.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.dot.widthAnchor.constraint(equalToConstant: 7),
            self.dot.heightAnchor.constraint(equalToConstant: 7),
            self.name.leadingAnchor.constraint(equalTo: self.dot.trailingAnchor, constant: 6),
            self.name.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.name.trailingAnchor.constraint(lessThanOrEqualTo: self.count.leadingAnchor, constant: -4),
            self.count.trailingAnchor.constraint(equalTo: self.bar.leadingAnchor, constant: -8),
            self.count.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.count.widthAnchor.constraint(equalToConstant: 56),
            self.bar.trailingAnchor.constraint(equalTo: self.cpu.leadingAnchor, constant: -6),
            self.bar.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.bar.widthAnchor.constraint(equalToConstant: 36),
            self.bar.heightAnchor.constraint(equalToConstant: 4),
            self.cpu.trailingAnchor.constraint(equalTo: self.mem.leadingAnchor, constant: -6),
            self.cpu.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.cpu.widthAnchor.constraint(equalToConstant: 34),
            self.mem.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -2),
            self.mem.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.mem.widthAnchor.constraint(equalToConstant: 46)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func set(_ g: AgentGroup_t, total: Double) {
        self.name.stringValue = g.name
        if g.counted && g.instances > 0 {
            self.count.stringValue = "\(g.instances) · \(g.processes)p"
        } else {
            self.count.stringValue = g.processes > 0 ? "\(g.processes)p" : "–"
        }
        self.cpu.stringValue = percent(g.cpu)
        self.mem.stringValue = g.processes > 0 ? memory(g.memory) : "–"
        self.bar.share = total > 0 ? g.cpu / total : 0
        self.alphaValue = g.processes > 0 ? 1 : 0.45
    }
}

private class ProcessRow: NSView {
    let name = label("", size: 11)
    let group = label("", size: 10, color: .secondaryLabelColor, align: .right)
    let cpu = label("", size: 11, align: .right, mono: true)
    let mem = label("", size: 11, color: .secondaryLabelColor, align: .right, mono: true)
    
    init() {
        super.init(frame: .zero)
        self.translatesAutoresizingMaskIntoConstraints = false
        [self.name, self.group, self.cpu, self.mem].forEach { self.addSubview($0) }
        self.name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            self.heightAnchor.constraint(equalToConstant: 18),
            self.name.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 2),
            self.name.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.name.trailingAnchor.constraint(lessThanOrEqualTo: self.group.leadingAnchor, constant: -4),
            self.group.trailingAnchor.constraint(equalTo: self.cpu.leadingAnchor, constant: -6),
            self.group.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.group.widthAnchor.constraint(equalToConstant: 64),
            self.cpu.trailingAnchor.constraint(equalTo: self.mem.leadingAnchor, constant: -6),
            self.cpu.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.cpu.widthAnchor.constraint(equalToConstant: 34),
            self.mem.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -2),
            self.mem.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.mem.widthAnchor.constraint(equalToConstant: 46)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func set(_ p: AgentProcess_t) {
        self.name.stringValue = p.name
        self.group.stringValue = p.group
        self.cpu.stringValue = percent(p.cpu)
        self.mem.stringValue = memory(p.memory)
    }
}

internal class AgentsPopup: PopupWrapper {
    private struct State {
        var value: Agents_t
        var levels: AgentsLevels
        var latency: Double
    }
    
    private let cache = PopupCache<State>()
    
    private var cpuTile: PressureTile? = nil
    private var memTile: PressureTile? = nil
    private var diskTile: PressureTile? = nil
    private var alertsView: NSStackView? = nil
    private var groupsView: NSStackView? = nil
    private var groupRows: [GroupRow] = []
    private var groupNames: [String] = []
    private var processRows: [ProcessRow] = []
    private var footer: NSTextField? = nil
    
    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))
        self.orientation = .vertical
        self.alignment = .leading
        self.spacing = Constants.Popup.margins
        self.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: Constants.Popup.margins, right: 0)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func loadContent() {
        let cpu = PressureTile("CPU")
        let mem = PressureTile(localizedString("Memory"))
        let disk = PressureTile(localizedString("Disk"))
        let tiles = NSStackView(views: [cpu, mem, disk])
        tiles.orientation = .horizontal
        tiles.distribution = .fillEqually
        tiles.spacing = 6
        self.cpuTile = cpu
        self.memTile = mem
        self.diskTile = disk
        self.addSection(tiles)
        
        let alerts = NSStackView()
        alerts.orientation = .vertical
        alerts.alignment = .leading
        alerts.spacing = 2
        alerts.isHidden = true
        self.alertsView = alerts
        self.addSection(alerts)
        
        self.addSection(self.header(localizedString("Process groups")))
        let groups = NSStackView()
        groups.orientation = .vertical
        groups.spacing = 0
        self.groupsView = groups
        self.addSection(groups)
        self.groupRows = []
        self.groupNames = []
        
        self.addSection(self.header(localizedString("Top processes")))
        let processes = NSStackView()
        processes.orientation = .vertical
        processes.spacing = 0
        self.processRows = (0..<5).map { _ in ProcessRow() }
        self.processRows.forEach {
            processes.addArrangedSubview($0)
            $0.widthAnchor.constraint(equalTo: processes.widthAnchor).isActive = true
        }
        self.addSection(processes)
        
        let footer = label("", size: 9, color: .tertiaryLabelColor)
        self.footer = footer
        self.addSection(footer)
        
        self.replay(self.cache, render: self.render)
        self.resizeToFitContent()
    }
    
    public override func unloadContent() {
        self.cpuTile = nil
        self.memTile = nil
        self.diskTile = nil
        self.alertsView = nil
        self.groupsView = nil
        self.groupRows = []
        self.groupNames = []
        self.processRows = []
        self.footer = nil
    }
    
    private func header(_ title: String) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        let titleField = label(title.uppercased(), size: 9, weight: .semibold, color: .secondaryLabelColor)
        let n = label(localizedString("Inst · proc"), size: 9, color: .tertiaryLabelColor, align: .right)
        let c = label("CPU", size: 9, color: .tertiaryLabelColor, align: .right)
        let m = label(localizedString("Memory"), size: 9, color: .tertiaryLabelColor, align: .right)
        [titleField, n, c, m].forEach { view.addSubview($0) }
        let isGroups = title == localizedString("Process groups")
        n.isHidden = !isGroups
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 16),
            titleField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            titleField.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            m.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
            m.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            m.widthAnchor.constraint(equalToConstant: 46),
            c.trailingAnchor.constraint(equalTo: m.leadingAnchor, constant: -6),
            c.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            c.widthAnchor.constraint(equalToConstant: 34),
            n.trailingAnchor.constraint(equalTo: c.leadingAnchor, constant: -50),
            n.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        return view
    }
    
    internal func callback(_ value: Agents_t, levels: AgentsLevels, latency: Double) {
        self.apply(State(value: value, levels: levels, latency: latency), to: self.cache, render: self.render)
    }
    
    private func render(_ state: State) {
        let v = state.value
        let l = state.levels
        
        self.cpuTile?.set(
            percent(v.cpu),
            level: l.cpu,
            String(format: "load %.1f", v.load.first ?? 0),
            String(format: "%.1f · %.1f · %dc", v.load.count > 1 ? v.load[1] : 0, v.load.count > 2 ? v.load[2] : 0, v.cores)
        )
        self.memTile?.set(
            "\(v.pressure)%",
            level: l.memory,
            "\(memory(v.memoryUsed)) / \(memory(v.memoryTotal))",
            v.swapUsed > 0 ? "swap \(memory(v.swapUsed))" : "swap 0"
        )
        self.diskTile?.set(
            String(format: "%.0f ms", state.latency),
            level: l.disk,
            "R \(speed(v.diskRead)) W \(speed(v.diskWrite)) MB/s",
            "\(memory(v.diskFree)) free"
        )
        
        if let alerts = self.alertsView {
            alerts.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (level, message) in l.messages {
                let field = label("● " + message, size: 10, weight: .medium, color: level.color)
                alerts.addArrangedSubview(field)
            }
            alerts.isHidden = l.messages.isEmpty
        }
        
        if let groupsView = self.groupsView {
            let names = v.groups.map { $0.name }
            if names != self.groupNames {
                groupsView.arrangedSubviews.forEach { $0.removeFromSuperview() }
                self.groupRows = names.indices.map { i in
                    GroupRow(color: i == names.count - 1 ? .tertiaryLabelColor : groupPalette[i % groupPalette.count])
                }
                self.groupRows.forEach {
                    groupsView.addArrangedSubview($0)
                    $0.widthAnchor.constraint(equalTo: groupsView.widthAnchor).isActive = true
                }
                self.groupNames = names
            }
            let total = v.groups.reduce(0) { $0 + $1.cpu }
            for (row, g) in zip(self.groupRows, v.groups) {
                row.set(g, total: total)
            }
        }
        
        for (i, row) in self.processRows.enumerated() {
            if i < v.top.count {
                row.set(v.top[i])
                row.isHidden = false
            } else {
                row.isHidden = true
            }
        }
        
        if let footer = self.footer {
            if let err = v.rulesError {
                footer.stringValue = "⚠︎ \(err)"
                footer.textColor = .systemOrange
            } else {
                footer.stringValue = localizedString("CPU is a share of all cores. Groups follow the rules in agents.json.")
                footer.textColor = .tertiaryLabelColor
            }
        }
        
        self.resizeToFitContent()
    }
}
