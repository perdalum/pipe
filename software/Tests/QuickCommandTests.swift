import AppKit

@main @MainActor enum QuickCommandTests {
    static func main() async throws {
        let suite = "PipeQuickTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: config) }
        let runner = ShellRunner(configurationURL: config)
        let session = CommandSession(input: "", isQuickCommand: true, runner: runner)
        session.history = CommandHistory(defaults: defaults)
        session.close = { fatalError("Quick Command closed the prompt") }
        let clipboard = NSPasteboard.general.changeCount
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("original", forType: .string)
        let before = board.changeCount
        session.copyDisplayedResult(to: board)
        precondition(board.changeCount == before)
        session.fieldText = "date"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.lastPreview?.command == "date")
        precondition(session.lastPreview?.text.isEmpty == false)
        session.fieldText = "cat"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.lastPreview?.text == "")
        session.copyDisplayedResult(to: board)
        precondition(board.changeCount == before)
        session.fieldText = "print -u2 quick-error; exit 7"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.diagnostic?.contains("quick-error") == true && session.lastPreview == nil)
        session.copyDisplayedResult(to: board)
        precondition(board.changeCount == before)

        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        let path = marker.path.replacingOccurrences(of: "'", with: "'\\''")
        session.fieldText = "print run >> '\(path)'; for n in {1..1200}; do print -r -- \" $n\"; done"
        session.submit()
        session.copyDisplayedResult(to: board)
        precondition(board.changeCount == before)
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        let expected = (1...1200).map { " \($0)" }.joined(separator: "\n")
        precondition(session.lastPreview?.text == expected)
        let selection = CommandSession(input: String(repeating: "🌍", count: 20_000) + "\n" + expected, runner: runner)
        selection.history = CommandHistory(defaults: defaults)
        selection.fieldText = "cat"
        selection.submit(.preview)
        while selection.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(selection.lastPreview?.text == String(repeating: "🌍", count: 20_000) + "\n" + expected)
        selection.fieldText = #"cat; printf '\377'"#
        selection.submit(.preview)
        while selection.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(selection.lastPreview == nil && selection.diagnostic?.contains("UTF-8") == true)
        session.fieldText += "; print edited"
        var closed = false
        session.close = { closed = true }
        session.copyDisplayedResult(to: board)
        precondition(board.string(forType: .string) == expected && closed && session.returnsToSourceOnClose)
        let repeated = CommandSession(input: "", isQuickCommand: true, runner: runner)
        repeated.history = CommandHistory(defaults: defaults)
        repeated.fieldText = #"printf 'blank\n\n'"#
        repeated.submit()
        while repeated.running { try await Task.sleep(for: .milliseconds(10)) }
        repeated.copyDisplayedResult(to: board)
        precondition(board.string(forType: .string) == "blank\n")

        let insertion = CommandSession(input: "", insertionPasteboard: board, runner: runner)
        insertion.history = CommandHistory(defaults: defaults)
        insertion.fieldText = #"printf '\r\n'"#
        insertion.submit()
        while insertion.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(!insertion.didInsert && board.string(forType: .string) == "blank\n")
        insertion.fieldText = #"printf 'insert\r\n\r\n'"#
        insertion.submit()
        while insertion.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(insertion.didInsert && board.string(forType: .string) == "insert\r\n")
        try "PIPE_PRESERVE_TRAILING_NEWLINE=1".write(to: config, atomically: true, encoding: .utf8)
        insertion.fieldText = #"printf '\r\n'"#
        insertion.submit()
        while insertion.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(insertion.didInsert && board.string(forType: .string) == "\r\n")
        repeated.submit()
        while repeated.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(repeated.lastPreview?.text == "blank\n\n")
        // Copy the displayed text even if .piperc changes before ⌘Return.
        try "PIPE_PRESERVE_TRAILING_NEWLINE=0".write(to: config, atomically: true, encoding: .utf8)
        repeated.copyDisplayedResult(to: board)
        precondition(board.string(forType: .string) == "blank\n\n")
        let runs = try String(contentsOf: marker, encoding: .utf8)
        precondition(runs == "run\n")
        precondition(clipboard == NSPasteboard.general.changeCount)
        print("Quick Command display, single execution, exact result copy, and close checks passed.")
    }
}
