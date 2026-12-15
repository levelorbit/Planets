import Foundation

public struct ConfigReview: Sendable {
    public struct Issue: Sendable {
        public let title: String
        public let detail: String
        public let choices: [Choice]
        public let conflict: Bool
        fileprivate let warning: String?
    }

    public struct Choice: Sendable {
        public let title: String
        fileprivate let edits: [Edit]
    }

    fileprivate enum Edit: Sendable {
        case disable(TOML.Statement)
        case enableSmartGaps(Range<Int>)
    }

    public let source: String
    public let result: Result<(config: Config, warnings: [String]), Error>
    public let issues: [Issue]
    public let otherWarnings: [String]

    public init(_ text: String) {
        source = text
        var parser = TOML.Parser(Array(text.unicodeScalars))
        do {
            let root = try parser.document()
            var parsed = try Config.parseSettings(root)
            issues = Self.check(parser, config: parsed.config)
            otherWarnings = parsed.warnings
            parsed.warnings += issues.compactMap(\.warning)
            result = .success(parsed)
        } catch {
            result = .failure(error)
            otherWarnings = []
            if let (first, second) = parser.duplicate {
                issues = [Self.conflict(first.path.joined(separator: "."), [first, second], in: parser, duplicate: true)]
            } else {
                issues = []
            }
        }
    }

    private static func check(_ parser: TOML.Parser, config: Config) -> [Issue] {
        let entries = parser.statements.filter { $0.value != nil }
        var issues: [Issue] = []
        let sections = [
            ("general", ["shortcut_key", "ignore", "only", "auto_update"]),
            ("tiling", ["gaps", "inner_gap", "outer_gap", "smart_gaps"]),
            ("mouse", ["drag_to_swap", "drag_key", "focus_follows_mouse"])
        ]
        for (section, keys) in sections {
            for key in keys {
                var paths = [[section, key], [key]]
                if key == "shortcut_key" { paths = [["general", "mod"], ["general", key], ["mod"], [key]] }
                if key == "drag_key" { paths.insert(["mouse", "modifier"], at: 0) }
                let matches = paths.compactMap { path in entries.first { $0.path == path } }
                let values = matches.compactMap { normalized($0.value, key: key, config: config) }
                guard values.count == matches.count else { continue }
                if let first = values.first, values.contains(where: { $0 != first }) {
                    issues.append(conflict(key, matches, in: parser))
                } else if key == "smart_gaps", matches.count == 1, let match = matches.first,
                          match.value == .bool(false), let range = match.valueRange {
                    issues.append(Issue(title: "Use smart gaps", detail: "Remove the outer gap when there’s just one tile.",
                                        choices: [Choice(title: "Use Smart Gaps", edits: [.enableSmartGaps(range)])], conflict: false, warning: nil))
                }
            }
        }
        var bindings: [KeyChord: [TOML.Statement]] = [:]
        for section in ["keys", "shortcuts"] {
            let shortcuts = entries.filter { $0.path.count == 2 && $0.path[0] == section }
            for entry in shortcuts.sorted(by: { $0.path[1] < $1.path[1] }) {
                if let chord = try? KeyChord.parse(entry.path[1], mod: config.mod) {
                    bindings[chord, default: []].append(entry)
                }
            }
        }
        for chord in bindings.keys.sorted(by: { $0.description < $1.description }) {
            guard let matches = bindings[chord], matches.count > 1 else { continue }
            let commands = matches.map { entry in try? Command.parse(entry.value?.string ?? "") }
            if commands.contains(where: { $0 != commands[0] }) {
                issues.append(conflict("\(chord) Shortcut", matches, in: parser))
            }
        }
        let obsolete = parser.statements.filter { $0.path.first == "appearance" }
        if !obsolete.isEmpty {
            issues.append(Issue(title: "Clean up old appearance settings", detail: "Comment out [appearance]. Planets no longer uses it.",
                                choices: [Choice(title: "Comment Out", edits: obsolete.map(Edit.disable))], conflict: false,
                                warning: "unknown setting 'appearance'"))
        }
        return issues
    }

    private static func normalized(_ value: TOMLValue?, key: String, config: Config) -> TOMLValue? {
        switch key {
        case "shortcut_key", "drag_key":
            guard let text = value?.string, let modifiers = try? Config.parseModifiers(text, context: key, mod: key == "drag_key" ? config.mod : nil) else { return nil }
            return .integer(modifiers.rawValue)
        case "gaps", "inner_gap", "outer_gap":
            return value?.double.map { .float(max(0, $0)) }
        case "only", "ignore":
            return value?.strings.map { .array($0.sorted().map(TOMLValue.string)) }
        default:
            return value?.bool.map(TOMLValue.bool)
        }
    }

    private static func conflict(_ title: String, _ matches: [TOML.Statement], in parser: TOML.Parser, duplicate: Bool = false) -> Issue {
        let summary = duplicate ? "This key is set twice. Planets can’t load this file." : "Planets currently uses line \(matches[matches.count - 1].line)."
        let choices = matches.map { entry in
            let value = entry.valueRange.map { String(String.UnicodeScalarView(parser.s[$0])) } ?? ""
            let line = "Line \(entry.line)   \(entry.path.joined(separator: ".")) = \(value)"
            return Choice(title: line, edits: matches.filter { $0.start != entry.start }.map(Edit.disable))
        }
        let numbers = matches.map { String($0.line) }.joined(separator: ", ")
        let label = title.contains(" ") ? title : title.replacingOccurrences(of: "_", with: " ").capitalized
        return Issue(title: label, detail: summary, choices: choices, conflict: true,
                     warning: "conflicting \(title) on lines \(numbers). \(summary)")
    }

    public func applying(_ selections: [Int: Int]) throws -> String {
        guard !selections.isEmpty else { throw ConfigError("Choose a change to apply.") }
        let edits = try selections.flatMap { issue, index -> [Edit] in
            guard issues.indices.contains(issue), issues[issue].choices.indices.contains(index) else {
                throw ConfigError("This choice is no longer available.")
            }
            return issues[issue].choices[index].edits
        }
        let original = Array(source.unicodeScalars)
        var scalars = original
        var changes: [(Range<Int>, String)] = []
        for edit in edits {
            switch edit {
            case .enableSmartGaps(let range):
                changes.append((range, "true"))
            case .disable(let entry):
                changes.append((entry.start..<entry.start, "# "))
                if let range = entry.valueRange {
                    for index in range where original[index] == "\n" {
                        let start = index + 1
                        changes.append((start..<start, "# "))
                    }
                }
            }
        }
        for (range, replacement) in changes.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            scalars.replaceSubrange(range, with: replacement.unicodeScalars)
        }
        let updated = String(String.UnicodeScalarView(scalars))
        _ = try Config.parse(updated)
        return updated
    }
}
