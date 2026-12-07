//
//  AgentsRules.swift
//  Stats (Agents module)
//
//  Process group rules. A rule names a group (Claude, Codex, Orca, ...) and the
//  executable names that belong to it. Rules are read from a JSON file so they
//  can be changed without a rebuild:
//
//      ~/Library/Application Support/Stats/agents.json
//
//  Matching is done on the executable file name (the last path component of
//  the binary), case-insensitive, with shell globs (`*`, `?`).
//

import Foundation

public struct AgentRule: Codable, Equatable {
    /// Group name shown in the popup.
    public var name: String
    /// Executable names (globs) that belong to the group.
    public var match: [String]
    /// Executable names (globs) counted as one running instance ("5 sessions").
    /// Empty means the group shows a process count instead.
    public var count: [String]
    /// Child processes (shells, MCP servers, tools) are attributed to this group.
    public var children: Bool
    /// The group gives way when one of its processes runs under a `children`
    /// group, e.g. `node` started by Claude counts as Claude, not Node.
    public var yield: Bool
    /// The instance count of this group is added to the menu bar agent counter.
    public var agent: Bool
    
    public init(name: String, match: [String], count: [String] = [], children: Bool = true, yield: Bool = false, agent: Bool = false) {
        self.name = name
        self.match = match
        self.count = count
        self.children = children
        self.yield = yield
        self.agent = agent
    }
    
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decode(String.self, forKey: .name)
        self.match = try c.decodeIfPresent([String].self, forKey: .match) ?? []
        self.count = try c.decodeIfPresent([String].self, forKey: .count) ?? []
        self.children = try c.decodeIfPresent(Bool.self, forKey: .children) ?? true
        self.yield = try c.decodeIfPresent(Bool.self, forKey: .yield) ?? false
        self.agent = try c.decodeIfPresent(Bool.self, forKey: .agent) ?? false
    }
}

public struct AgentRulesFile: Codable {
    public var groups: [AgentRule]
}

public enum AgentRules {
    public static let defaults: [AgentRule] = [
        AgentRule(name: "Claude", match: ["claude", "claude.exe"], count: ["claude", "claude.exe"], children: true, agent: true),
        AgentRule(name: "Codex", match: ["codex", "codex-*"], count: ["codex"], children: true, agent: true),
        AgentRule(name: "Orca", match: ["Orca", "Orca *", "orca-*"], count: ["Orca"], children: false),
        AgentRule(
            name: "Node/Build",
            match: [
                "node", "npm", "npx", "pnpm", "yarn", "bun", "deno", "tsc", "tsserver", "esbuild", "vite", "turbo", "webpack",
                "python*", "uv", "cargo", "rustc", "go", "make", "clang*", "swift*", "java"
            ],
            children: true,
            yield: true
        ),
        AgentRule(
            name: "VM",
            match: ["VBox*", "VirtualBox*", "com.apple.Virtualization.VirtualMachine", "com.docker.*", "Docker*", "qemu*", "limactl"],
            count: ["VBoxHeadless", "VirtualBoxVM", "com.apple.Virtualization.VirtualMachine", "qemu-system-*"],
            children: true
        ),
        AgentRule(
            name: "Browser",
            match: ["Google Chrome*", "Chromium*", "Safari", "com.apple.WebKit.*", "firefox", "Arc*", "Brave Browser*", "Microsoft Edge*"],
            count: ["Google Chrome", "Chromium", "Safari", "firefox", "Arc", "Brave Browser", "Microsoft Edge"],
            children: true
        )
    ]
    
    public static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Stats", isDirectory: true).appendingPathComponent("agents.json")
    }
    
    /// Rules from the JSON file, or the defaults when the file is missing or invalid.
    public static func load() -> (rules: [AgentRule], error: String?) {
        let url = AgentRules.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (AgentRules.defaults, nil)
        }
        do {
            let data = try Data(contentsOf: url)
            let file = try JSONDecoder().decode(AgentRulesFile.self, from: data)
            if file.groups.isEmpty {
                return (AgentRules.defaults, "no groups in \(url.lastPathComponent)")
            }
            return (file.groups, nil)
        } catch let err {
            return (AgentRules.defaults, "\(url.lastPathComponent): \(err.localizedDescription)")
        }
    }
    
    /// Writes the defaults to the JSON file (used by "Open rules file" and "Reset").
    @discardableResult
    public static func writeDefaults() -> Bool {
        let url = AgentRules.fileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(AgentRulesFile(groups: AgentRules.defaults))
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// Compiled rules: resolves a process (and its ancestors) to a group index.
public final class AgentMatcher {
    public let rules: [AgentRule]
    private let match: [[String]]
    private let count: [[String]]
    
    public init(_ rules: [AgentRule]) {
        self.rules = rules
        self.match = rules.map { $0.match.map { $0.lowercased() } }
        self.count = rules.map { $0.count.map { $0.lowercased() } }
    }
    
    private static func glob(_ pattern: String, _ name: String) -> Bool {
        if !pattern.contains("*") && !pattern.contains("?") {
            return pattern == name
        }
        return fnmatch(pattern, name, 0) == 0
    }
    
    /// First group whose `match` list fits the executable name. `name` must be lowercased.
    public func group(of name: String) -> Int? {
        for (i, patterns) in self.match.enumerated() where patterns.contains(where: { AgentMatcher.glob($0, name) }) {
            return i
        }
        return nil
    }
    
    /// Whether the executable counts as one instance of the group. `name` must be lowercased.
    public func isInstance(_ name: String, group: Int) -> Bool {
        self.count[group].contains(where: { AgentMatcher.glob($0, name) })
    }
}
