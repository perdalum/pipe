import AppKit
import SwiftUI

@MainActor
final class CommandSession: ObservableObject {
    @Published var command = ""
    @Published private(set) var running = false
    @Published private(set) var diagnostic: String?
    var close: () -> Void = {}
    var history = CommandHistory()
    private let input: String
    private let runner = ShellRunner()
    private var dismissed = false

    init(input: String) {
        self.input = input
    }

    func submit() {
        guard !running, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        history.record(command)
        diagnostic = nil
        running = true
        runner.run(command: command, input: input) { [weak self] result in
            guard let self, !self.dismissed else { return }
            self.running = false
            switch result {
            case .success(let output):
                let board = NSPasteboard.general
                board.clearContents()
                if board.setString(output, forType: .string) {
                    self.close()
                } else {
                    self.diagnostic = "The command finished, but macOS could not copy the result."
                }
            case .failure(let error):
                self.diagnostic = error.localizedDescription
            }
        }
    }

    func dismiss() {
        dismissed = true
        runner.cancel()
    }
}

struct CommandPrompt: View {
    @ObservedObject var session: CommandSession
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Shell command", text: $session.command, prompt: Text("grep dalum | wc -l"))
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .help("Use ↑ and ↓ to browse command history.")
                .accessibilityHint("Use the up and down arrow keys to browse command history.")
                .disabled(session.running)
                .onSubmit { session.submit() }
            if let message = session.diagnostic {
                ScrollView {
                    Text(message).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 74)
            }
            HStack {
                if session.running {
                    ProgressView().controlSize(.small)
                    Text("Running…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { session.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Run and Copy") { session.submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.running || session.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { editing = true }
        .onChange(of: session.running) { _, running in if !running { editing = true } }
    }
}
