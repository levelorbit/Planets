import CoreGraphics
import Foundation

public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = Modifiers(rawValue: 1 << 0)
    public static let option = Modifiers(rawValue: 1 << 1)
    public static let control = Modifiers(rawValue: 1 << 2)
    public static let shift = Modifiers(rawValue: 1 << 3)

    public static let hyper: Modifiers = [.command, .option, .control, .shift]
    public static let meh: Modifiers = [.option, .control, .shift]

    public static func named(_ word: String) -> Modifiers? {
        switch word.lowercased() {
        case "cmd", "command", "super", "⌘": .command
        case "alt", "opt", "option", "⌥": .option
        case "ctrl", "control", "⌃": .control
        case "shift", "⇧": .shift
        case "hyper": .hyper
        case "meh": .meh
        default: nil
        }
    }

    public var symbols: String {
        var out = ""
        if contains(.control) { out += "⌃" }
        if contains(.option) { out += "⌥" }
        if contains(.shift) { out += "⇧" }
        if contains(.command) { out += "⌘" }
        return out
    }
}

public struct KeyChord: Hashable, Sendable, CustomStringConvertible {
    public var key: String
    public var modifiers: Modifiers

    public init(key: String, modifiers: Modifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    public static func parse(_ text: String, mod: Modifiers) throws -> KeyChord {
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        var key = parts.last ?? ""
        var modifierParts = parts.dropLast()
        if key.isEmpty, parts.count >= 2, parts[parts.count - 2].isEmpty {
            key = "plus"
            modifierParts = modifierParts.dropLast()
        }
        var modifiers: Modifiers = []
        for word in modifierParts where !word.isEmpty {
            let lower = word.lowercased()
            if lower == "mod" || lower == "shortcut" {
                modifiers.formUnion(mod)
            } else if let modifier = Modifiers.named(word) {
                modifiers.formUnion(modifier)
            } else {
                throw ConfigError("unknown modifier '\(word)' in '\(text)'")
            }
        }
        let normalized = KeyNames.normalize(key)
        guard KeyNames.isKnown(normalized) else { throw ConfigError("unknown key '\(key)' in '\(text)'") }
        return KeyChord(key: normalized, modifiers: modifiers)
    }

    public var description: String { modifiers.symbols + KeyNames.symbol(for: key) }
}

public enum KeyNames {
    static let aliases: [String: String] = [
        "enter": "return", "esc": "escape", "del": "delete", "backspace": "delete",
        "-": "minus", "=": "equal", ",": "comma", ".": "period", "/": "slash", ";": "semicolon",
        "'": "quote", "`": "grave", "[": "leftbracket", "]": "rightbracket", "\\": "backslash",
        "bracketleft": "leftbracket", "bracketright": "rightbracket", "backtick": "grave",
        "arrowleft": "left", "arrowright": "right", "arrowup": "up", "arrowdown": "down",
    ]

    public static let special: [String] = [
        "return", "tab", "space", "delete", "escape", "left", "right", "up", "down",
        "minus", "equal", "comma", "period", "slash", "semicolon", "quote", "grave",
        "leftbracket", "rightbracket", "backslash", "home", "end", "pageup", "pagedown", "plus",
    ] + (1...20).map { "f\($0)" }

    public static func normalize(_ key: String) -> String {
        let lower = key.lowercased()
        return aliases[lower] ?? lower
    }

    public static func isKnown(_ key: String) -> Bool {
        if key.count == 1, let c = key.unicodeScalars.first, CharacterSet.alphanumerics.contains(c) { return true }
        return special.contains(key)
    }

    public static func symbol(for key: String) -> String {
        switch key {
        case "return": "↩"
        case "tab": "⇥"
        case "space": "Space"
        case "delete": "⌫"
        case "escape": "⎋"
        case "left": "←"
        case "right": "→"
        case "up": "↑"
        case "down": "↓"
        case "minus": "-"
        case "equal": "="
        case "plus": "+"
        case "comma": ","
        case "period": "."
        case "slash": "/"
        case "semicolon": ";"
        case "quote": "'"
        case "grave": "`"
        case "leftbracket": "["
        case "rightbracket": "]"
        case "backslash": "\\"
        default: key.uppercased()
        }
    }
}

public struct KeyBinding: Equatable, Sendable {
    public var chord: KeyChord
    public var command: Command
}

public struct WindowRule: Equatable, Sendable {
    public var app: String?
    public var title: String?
    public var float: Bool?
    public var workspace: String?
    public var ignore: Bool

    public init(app: String? = nil, title: String? = nil, float: Bool? = nil, workspace: String? = nil, ignore: Bool = false) {
        self.app = app
        self.title = title
        self.float = float
        self.workspace = workspace
        self.ignore = ignore
    }

    public func matches(bundleID: String?, appName: String, title windowTitle: String) -> Bool {
        if let app {
            let lower = app.lowercased()
            guard bundleID?.lowercased() == lower || appName.lowercased() == lower else { return false }
        }
        if let title, !windowTitle.localizedCaseInsensitiveContains(title) { return false }
        return app != nil || title != nil
    }
}

public struct ConfigError: Error, Equatable, CustomStringConvertible, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public struct Config: Equatable, Sendable {
    public var workspaces: [String] = (1...9).map(String.init)
    public var workspaceMonitors: [String: String] = [:]
    public var layout = LayoutSettings()
    public var mod: Modifiers = .option
    public var bindings: [KeyBinding] = []
    public var rules: [WindowRule] = Config.defaultRules
    public var ignoredApps: [String] = []
    public var onlyApps: [String]? = nil

    public var workspaceHUD = false
    public var dragToSwap = true
    public var mouseModifier: Modifiers = [.control, .option]
    public var focusFollowsMouse = false
    public var autoUpdate = true

    public init() {
        bindings = Config.defaultBindings(mod: mod, workspaces: workspaces)
    }

    public static let defaultRules: [WindowRule] = [
        WindowRule(app: "com.apple.systempreferences", float: true),
        WindowRule(app: "com.apple.calculator", float: true),
        WindowRule(app: "com.apple.archiveutility", float: true),
        WindowRule(app: "com.apple.ActivityMonitor", title: "CPU Load", float: true),
        WindowRule(app: "com.raycast.macos", ignore: true),
    ]

    public static let defaultBindingTable: [(String, String)] = {
        var table: [(String, String)] = [
            ("mod+h", "focus left"), ("mod+j", "focus down"), ("mod+k", "focus up"), ("mod+l", "focus right"),
            ("mod+shift+h", "move left"), ("mod+shift+j", "move down"), ("mod+shift+k", "move up"), ("mod+shift+l", "move right"),
        ]
        for n in 1...9 {
            table.append(("mod+\(n)", "workspace \(n)"))
            table.append(("mod+shift+\(n)", "move-to-workspace \(n)"))
        }
        table.append(("mod+b", "menubar"))
        return table
    }()

    public static let arrowBindingTable: [(String, String)] = [
        ("mod+left", "focus left"), ("mod+down", "focus down"), ("mod+up", "focus up"), ("mod+right", "focus right"),
        ("mod+shift+left", "move left"), ("mod+shift+down", "move down"), ("mod+shift+up", "move up"), ("mod+shift+right", "move right"),
    ]

    public static func defaultBindings(mod: Modifiers, workspaces: [String] = (1...9).map(String.init)) -> [KeyBinding] {
        var bindings: [KeyBinding] = []
        func add(_ chordText: String, _ command: Command) {
            guard let chord = try? KeyChord.parse(chordText, mod: mod) else { return }
            bindings.append(KeyBinding(chord: chord, command: command))
        }
        let directions: [(String, String, Direction)] = [
            ("h", "left", .left), ("j", "down", .down), ("k", "up", .up), ("l", "right", .right),
        ]
        for (letter, _, direction) in directions { add("mod+\(letter)", .focus(direction)) }
        for (letter, _, direction) in directions { add("mod+shift+\(letter)", .move(direction)) }
        for (index, name) in workspaces.prefix(9).enumerated() {
            let n = index + 1
            add("mod+\(n)", .workspace(.named(name)))
            add("mod+shift+\(n)", .moveToWorkspace(.named(name), follow: false))
        }
        add("mod+b", .menuBar(.toggle))
        let modifierCount = [Modifiers.command, .option, .control, .shift].filter { mod.contains($0) }.count
        if modifierCount > 1 {
            for (_, arrow, direction) in directions { add("mod+\(arrow)", .focus(direction)) }
            for (_, arrow, direction) in directions { add("mod+shift+\(arrow)", .move(direction)) }
        }
        return bindings
    }

    public func rule(bundleID: String?, appName: String, title: String) -> WindowRule? {
        rules.last { $0.matches(bundleID: bundleID, appName: appName, title: title) }
    }

    public func manages(bundleID: String?, appName: String) -> Bool {
        let names = [bundleID?.lowercased(), appName.lowercased()].compactMap { $0 }
        if ignoredApps.contains(where: { names.contains($0.lowercased()) }) { return false }
        if let onlyApps { return onlyApps.contains { names.contains($0.lowercased()) } }
        return true
    }
}

extension Config {
    public static func workspaceNamesProblem(_ names: [String]) -> String? {
        if names.isEmpty { return "there has to be at least one name" }
        if names.contains(World.scratchpad) { return "“\(World.scratchpad)” is the scratchpad’s own name" }
        return Set(names).count == names.count ? nil : "each name can be used only once"
    }

    public static func parse(_ text: String) throws -> (config: Config, warnings: [String]) {
        let root = try TOML.parse(text)
        var config = Config()
        var warnings: [String] = []

        func check(_ table: [String: TOMLValue], _ name: String, known: Set<String>) {
            for key in table.keys.sorted() where !known.contains(key) {
                warnings.append("[\(name)] has an unknown key '\(key)'")
            }
        }

        let knownTopLevel: Set<String> = [
            "shortcut_key", "mod", "gaps", "inner_gap", "outer_gap", "smart_gaps",
            "workspaces", "monitors", "ignore", "only", "workspace_overlay", "workspace_hud",
            "auto_update", "drag_to_swap", "drag_key", "focus_follows_mouse",
            "shortcuts", "keys", "app", "rule",
            "general", "tiling", "appearance", "mouse",
        ]
        for key in root.keys.sorted() where !knownTopLevel.contains(key) {
            warnings.append("unknown setting '\(key)'")
        }

        func parseModifiers(_ text: String, context: String, allowMod: Bool) throws -> Modifiers {
            var modifiers: Modifiers = []
            for raw in text.split(separator: "+") {
                let word = raw.trimmingCharacters(in: .whitespaces)
                guard !word.isEmpty else { continue }
                let lower = word.lowercased()
                if allowMod && (lower == "mod" || lower == "shortcut") {
                    modifiers.formUnion(config.mod)
                    continue
                }
                guard let parsed = Modifiers.named(word) else {
                    throw ConfigError("\(context): unknown modifier '\(word)' (use option, command, control, shift, or control+option)")
                }
                modifiers.formUnion(parsed)
            }
            guard !modifiers.isEmpty else {
                throw ConfigError("\(context): expected a key like option, command, control, or control+option")
            }
            return modifiers
        }

        func parseWorkspaces(_ names: [TOMLValue], context: String) throws {
            let parsed = names.compactMap { $0.string ?? $0.int.map(String.init) }
            if let problem = Config.workspaceNamesProblem(parsed) { throw ConfigError("\(context): \(problem)") }
            config.workspaces = parsed
        }

        if let general = root["general"]?.table {
            check(general, "general", known: ["shortcut_key", "mod", "ignore", "only", "auto_update"])
            if let mod = general["mod"]?.string { config.mod = try parseModifiers(mod, context: "[general] mod", allowMod: false) }
            if let mod = general["shortcut_key"]?.string { config.mod = try parseModifiers(mod, context: "[general] shortcut_key", allowMod: false) }
            if let ignore = general["ignore"]?.strings { config.ignoredApps = ignore }
            if let only = general["only"]?.strings { config.onlyApps = only.isEmpty ? nil : only }
            if let update = general["auto_update"]?.bool { config.autoUpdate = update }
        }

        if let mod = root["mod"]?.string { config.mod = try parseModifiers(mod, context: "mod", allowMod: false) }
        if let mod = root["shortcut_key"]?.string { config.mod = try parseModifiers(mod, context: "shortcut_key", allowMod: false) }
        if let ignore = root["ignore"]?.strings { config.ignoredApps = ignore }
        if let only = root["only"]?.strings { config.onlyApps = only.isEmpty ? nil : only }
        if let update = root["auto_update"]?.bool { config.autoUpdate = update }

        if let tiling = root["tiling"]?.table {
            check(tiling, "tiling", known: ["gaps", "inner_gap", "outer_gap", "smart_gaps"])
            if let gaps = tiling["gaps"]?.double { config.layout.innerGap = CGFloat(max(0, gaps)); config.layout.outerGap = CGFloat(max(0, gaps)) }
            if let inner = tiling["inner_gap"]?.double { config.layout.innerGap = CGFloat(max(0, inner)) }
            if let outer = tiling["outer_gap"]?.double { config.layout.outerGap = CGFloat(max(0, outer)) }
            if let smart = tiling["smart_gaps"]?.bool { config.layout.smartGaps = smart }
        }

        if let gaps = root["gaps"]?.double { config.layout.innerGap = CGFloat(max(0, gaps)); config.layout.outerGap = CGFloat(max(0, gaps)) }
        if let inner = root["inner_gap"]?.double { config.layout.innerGap = CGFloat(max(0, inner)) }
        if let outer = root["outer_gap"]?.double { config.layout.outerGap = CGFloat(max(0, outer)) }
        if let smart = root["smart_gaps"]?.bool { config.layout.smartGaps = smart }

        if let workspaces = root["workspaces"] {
            switch workspaces {
            case .array(let names):
                try parseWorkspaces(names, context: "workspaces")
            case .table(let table):
                check(table, "workspaces", known: ["names", "monitors"])
                if let pins = table["monitors"]?.table {
                    config.workspaceMonitors = pins.compactMapValues { $0.string ?? $0.int.map(String.init) }
                }
                if let names = table["names"]?.array {
                    try parseWorkspaces(names, context: "[workspaces] names")
                }
            default:
                throw ConfigError("workspaces: expected a list like [\"1\", \"2\", \"3\"]")
            }
        }
        if let pins = root["monitors"]?.table {
            config.workspaceMonitors = pins.compactMapValues { $0.string ?? $0.int.map(String.init) }
        }

        if let appearance = root["appearance"]?.table {
            check(appearance, "appearance", known: ["workspace_overlay", "workspace_hud"])
            if let hud = appearance["workspace_hud"]?.bool { config.workspaceHUD = hud }
            if let overlay = appearance["workspace_overlay"]?.bool { config.workspaceHUD = overlay }
        }
        if let hud = root["workspace_hud"]?.bool { config.workspaceHUD = hud }
        if let overlay = root["workspace_overlay"]?.bool { config.workspaceHUD = overlay }

        if let mouse = root["mouse"]?.table {
            check(mouse, "mouse", known: ["drag_to_swap", "modifier", "drag_key", "focus_follows_mouse"])
            if let drag = mouse["drag_to_swap"]?.bool { config.dragToSwap = drag }
            if let follows = mouse["focus_follows_mouse"]?.bool { config.focusFollowsMouse = follows }
            if let modifier = mouse["modifier"]?.string { config.mouseModifier = try parseModifiers(modifier, context: "[mouse] modifier", allowMod: true) }
            if let modifier = mouse["drag_key"]?.string { config.mouseModifier = try parseModifiers(modifier, context: "[mouse] drag_key", allowMod: true) }
        }
        if let drag = root["drag_to_swap"]?.bool { config.dragToSwap = drag }
        if let follows = root["focus_follows_mouse"]?.bool { config.focusFollowsMouse = follows }
        if let modifier = root["drag_key"]?.string { config.mouseModifier = try parseModifiers(modifier, context: "drag_key", allowMod: true) }

        config.bindings = Config.defaultBindings(mod: config.mod, workspaces: config.workspaces)
        let shortcutSections = [("keys", root["keys"]?.table), ("shortcuts", root["shortcuts"]?.table)]
        if shortcutSections.contains(where: { $0.1 != nil }) {
            var byChord: [KeyChord: Int] = [:]
            for (index, binding) in config.bindings.enumerated() { byChord[binding.chord] = index }
            var removed = Set<Int>()
            for (section, table) in shortcutSections {
                guard let table else { continue }
                for (chordText, value) in table.sorted(by: { $0.key < $1.key }) {
                    let chord = try KeyChord.parse(chordText, mod: config.mod)
                    guard let commandText = value.string else { throw ConfigError("[\(section)] \(chordText): expected a command in quotes") }
                    let trimmed = commandText.trimmingCharacters(in: .whitespaces).lowercased()
                    if trimmed.isEmpty || trimmed == "none" || trimmed == "off" {
                        if let index = byChord[chord] { removed.insert(index) }
                        continue
                    }
                    let command: Command
                    do { command = try Command.parse(commandText) } catch { throw ConfigError("[\(section)] \(chordText): \(error)") }
                    if let index = byChord[chord] {
                        config.bindings[index].command = command
                        removed.remove(index)
                    } else {
                        byChord[chord] = config.bindings.count
                        config.bindings.append(KeyBinding(chord: chord, command: command))
                    }
                }
            }
            config.bindings = config.bindings.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
        }

        for (section, rules) in [("rule", root["rule"]?.array), ("app", root["app"]?.array)] {
            guard let rules else { continue }
            for (index, value) in rules.enumerated() {
                guard let table = value.table else { continue }
                check(table, "\(section) \(index + 1)", known: ["name", "app", "title", "float", "workspace", "ignore"])
                let rule = WindowRule(
                    app: table["name"]?.string ?? table["app"]?.string,
                    title: table["title"]?.string,
                    float: table["float"]?.bool,
                    workspace: table["workspace"]?.string ?? table["workspace"]?.int.map(String.init),
                    ignore: table["ignore"]?.bool ?? false
                )
                guard rule.app != nil || rule.title != nil else {
                    warnings.append("\(section) \(index + 1) matches nothing: give it a name or a title")
                    continue
                }
                config.rules.append(rule)
            }
        }
        return (config, warnings)
    }

    public static let defaultFileContents = """
        # Planets settings
        # Save this file to apply changes right away.
        # If there is a mistake, Planets keeps working and shows the error in the menu.

        # The key held for shortcuts: "option", "command", "control", or "control+option"
        shortcut_key = "option"

        # Space between windows (0 for no gaps)
        gaps = 10

        # Apps Planets should leave alone, e.g. ["Finder", "Music"]
        ignore = []

        # Show a brief overlay when switching workspaces
        workspace_overlay = false

        # Install updates automatically when your Mac is idle
        auto_update = true

        # Add, change, or turn off a shortcut (set to "none" to turn it off)
        # [shortcuts]
        # "option+tab" = "workspace back"
        # "option+f" = "zoom toggle"
        # "option+b" = "none"

        # Rules for specific apps: float them or put them in a workspace
        # [[app]]
        # name = "Finder"
        # float = true
        #
        # [[app]]
        # name = "Slack"
        # workspace = "3"

        """
}
