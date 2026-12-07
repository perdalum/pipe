import Foundation

struct CommandHistory {
    private static let key = "commandHistory"
    private static let limit = 100
    private let defaults: UserDefaults

    // Slot zero holds this prompt's draft. The remaining slots are editable copies
    // of earlier commands, ordered from newest to oldest.
    private var lines: [String]
    private var index = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let commands = defaults.stringArray(forKey: Self.key) ?? []
        lines = [""] + commands.prefix(Self.limit)
    }

    mutating func record(_ command: String) {
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var commands = defaults.stringArray(forKey: Self.key) ?? []
        commands.removeAll { $0 == command }
        commands.insert(command, at: 0)
        let recent = Array(commands.prefix(Self.limit))
        defaults.set(recent, forKey: Self.key)
        lines = [""] + recent
        index = 0
    }

    mutating func older(from current: String) -> String? {
        move(to: index + 1, from: current)
    }

    mutating func newer(from current: String) -> String? {
        move(to: index - 1, from: current)
    }

    private mutating func move(to destination: Int, from current: String) -> String? {
        guard lines.indices.contains(destination) else { return nil }
        lines[index] = current
        index = destination
        return lines[index]
    }
}
