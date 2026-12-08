import AppKit

@main @MainActor enum ExecutionStatusTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let panel = ExecutionStatusPanel()
        defer { panel.dismiss() }
        precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)

        panel.start()
        try await Task.sleep(for: .milliseconds(200))
        precondition(!panel.isVisible)
        panel.copied()
        try await Task.sleep(for: .milliseconds(600))
        precondition(panel.isVisible && panel.title == "Copied to clipboard")
        precondition(!panel.isKeyWindow && !panel.isMainWindow)
        try await Task.sleep(for: .milliseconds(1150))
        precondition(panel.isVisible)
        try await Task.sleep(for: .milliseconds(400))
        precondition(!panel.isVisible)

        panel.start()
        try await Task.sleep(for: .milliseconds(650))
        precondition(panel.isVisible && panel.title == "Running…")
        panel.copied()
        precondition(panel.isVisible && panel.title == "Copied to clipboard")
        panel.dismiss()
        panel.start()
        panel.dismiss()
        try await Task.sleep(for: .milliseconds(650))
        precondition(!panel.isVisible)
        print("Execute status timing, replacement, cancellation and non-key window checks passed.")
    }
}
