import AppKit

@main @MainActor enum QuickCommandTests {
    static func main() async throws {
        let suite = "PipeQuickTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = CommandSession(input: "", isQuickCommand: true)
        session.history = CommandHistory(defaults: defaults)
        session.close = { fatalError("Quick Command closed the prompt") }
        let clipboard = NSPasteboard.general.changeCount
        session.fieldText = "date"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.lastPreview?.command == "date")
        precondition(session.lastPreview?.output.text.isEmpty == false)
        session.fieldText = "cat"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.lastPreview?.output.text == "")
        session.fieldText = "print -u2 quick-error; exit 7"
        session.submit()
        while session.running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.diagnostic?.contains("quick-error") == true && session.lastPreview == nil)
        precondition(clipboard == NSPasteboard.general.changeCount)
        print("Quick Command displayed date, delivered empty stdin and preserved clipboard on success and failure.")
    }
}
