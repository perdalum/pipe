import Foundation

struct CommandHistory {
    private static let key = "commandHistory"
    private static let limit = 100
    private let defaults: UserDefaults
    private var saved: [String]

    // Slot zero holds this prompt's draft. The remaining slots are editable copies
    // of earlier commands, ordered from newest to oldest.
    private var lines: [String]
    private var index = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let commands = defaults.stringArray(forKey: Self.key) ?? []
        saved = Array(commands.prefix(Self.limit))
        lines = [""] + saved
    }

    mutating func record(_ command: String) {
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var commands = defaults.stringArray(forKey: Self.key) ?? []
        commands.removeAll { $0 == command }
        commands.insert(command, at: 0)
        saved = Array(commands.prefix(Self.limit))
        defaults.set(saved, forKey: Self.key)
        lines = [""] + saved
        index = 0
    }

    func matching(_ term: String) -> [String] {
        guard !term.isEmpty else { return saved }
        return saved.filter { $0.range(of: term, options: [.literal, .caseInsensitive]) != nil }
    }

    mutating func recall(_ savedCommand: String, from current: String) -> String? {
        guard let match = saved.firstIndex(of: savedCommand) else { return nil }
        lines[index] = current
        index = match + 1
        lines[index] = saved[match]
        return lines[index]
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
