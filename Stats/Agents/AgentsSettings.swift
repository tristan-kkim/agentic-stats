//
//  AgentsSettings.swift
//  Stats (Agents module)
//

import Cocoa
import Kit

internal extension Notification.Name {
    // posted by any AgentsSettings instance (module page or overview) with userInfo["reload"] Bool
    static let agentsSettingsChanged = Notification.Name("agentsSettingsChanged")
}

internal class AgentsSettings: NSStackView, Settings_v {
    public var setInterval: ((_ value: Int) -> Void) = {_ in }
    
    private let title: String
    private let embedded: Bool
    private var updateIntervalValue: Int = 3
    
    private static let intervals: [KeyValue_t] = [
        KeyValue_t(key: "2", value: "2 sec"),
        KeyValue_t(key: "3", value: "3 sec"),
        KeyValue_t(key: "5", value: "5 sec"),
        KeyValue_t(key: "10", value: "10 sec")
    ]
    private static let loadFactors: [KeyValue_t] = [
        KeyValue_t(key: "1.5", value: "1.5× cores"),
        KeyValue_t(key: "2", value: "2× cores"),
        KeyValue_t(key: "3", value: "3× cores"),
        KeyValue_t(key: "4", value: "4× cores")
    ]
    private static let latencies: [KeyValue_t] = [
        KeyValue_t(key: "20", value: "20 ms"),
        KeyValue_t(key: "50", value: "50 ms"),
        KeyValue_t(key: "100", value: "100 ms"),
        KeyValue_t(key: "200", value: "200 ms")
    ]
    
    public init(_ module: ModuleType, embedded: Bool = false) {
        self.title = module.stringValue
        self.embedded = embedded
        super.init(frame: NSRect.zero)
        self.updateIntervalValue = Store.shared.int(key: "\(self.title)_updateInterval", defaultValue: self.updateIntervalValue)
        
        self.orientation = .vertical
        self.distribution = .gravityAreas
        self.spacing = Constants.Settings.margin
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func load(widgets: [widget_t]) {
        self.subviews.forEach { $0.removeFromSuperview() }
        
        if !self.embedded {
            self.addArrangedSubview(PreferencesSection([
                PreferencesRow(localizedString("Update interval"), component: self.selectView(
                    action: #selector(self.changeUpdateInterval),
                    items: AgentsSettings.intervals,
                    selected: "\(self.updateIntervalValue)"
                ))
            ]))
        }
        
        let thresholds = AgentsThresholds.current
        self.addArrangedSubview(PreferencesSection(title: localizedString("Agent alerts"), [
            PreferencesRow(localizedString("Load average alert"), component: self.selectView(
                action: #selector(self.changeLoadFactor),
                items: AgentsSettings.loadFactors,
                selected: Store.shared.string(key: "\(self.title)_loadFactor", defaultValue: "2")
            )),
            PreferencesRow(localizedString("Disk wait alert"), component: self.selectView(
                action: #selector(self.changeDiskLatency),
                items: AgentsSettings.latencies,
                selected: "\(Int(thresholds.diskLatency))"
            ))
        ]))
        
        let path = AgentRules.fileURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let buttons = NSStackView(views: [
            self.buttonView(#selector(self.openRules), text: localizedString("Open")),
            self.buttonView(#selector(self.reload), text: localizedString("Reload")),
            self.buttonView(#selector(self.resetRules), text: localizedString("Reset"))
        ])
        buttons.orientation = .horizontal
        buttons.spacing = 6
        self.addArrangedSubview(PreferencesSection(title: localizedString("Agent groups"), subtitle: path, [
            PreferencesRow(localizedString("Rules file"), component: buttons)
        ]))
    }
    
    @objc private func changeUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.updateIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateInterval", value: value)
        self.setInterval(value)
    }
    
    @objc private func changeLoadFactor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Store.shared.set(key: "\(self.title)_loadFactor", value: key)
        NotificationCenter.default.post(name: .agentsSettingsChanged, object: nil, userInfo: ["reload": false])
    }
    
    @objc private func changeDiskLatency(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        Store.shared.set(key: "\(self.title)_diskLatency", value: value)
        NotificationCenter.default.post(name: .agentsSettingsChanged, object: nil, userInfo: ["reload": false])
    }
    
    @objc private func openRules() {
        if !FileManager.default.fileExists(atPath: AgentRules.fileURL.path) {
            AgentRules.writeDefaults()
        }
        NSWorkspace.shared.open(AgentRules.fileURL)
    }
    
    @objc private func reload() {
        NotificationCenter.default.post(name: .agentsSettingsChanged, object: nil, userInfo: ["reload": true])
    }
    
    @objc private func resetRules() {
        AgentRules.writeDefaults()
        NotificationCenter.default.post(name: .agentsSettingsChanged, object: nil, userInfo: ["reload": true])
    }
}
