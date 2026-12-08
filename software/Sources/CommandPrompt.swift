import AppKit
import SwiftUI

@MainActor
final class CommandSession: ObservableObject {
    @Published var fieldText = "" {
        didSet {
            // Return can commit the same text again. Keep the chosen match in that case.
            if searching, fieldText != oldValue { matchIndex = 0 }
        }
    }
    @Published private(set) var running = false
    @Published private(set) var diagnostic: String?
    @Published private var searchDraft: String?
    var searching: Bool { searchDraft != nil }
    @Published private(set) var matchIndex = 0
    var matches: [String] { history.matching(fieldText) }

    var close: () -> Void = {}
    var history = CommandHistory()
    private let input: String
    private let runner = ShellRunner()
    private var dismissed = false

    init(input: String) {
        self.input = input
    }

    func beginSearch() {
        guard !running, !searching else { return }
        searchDraft = fieldText
        fieldText = ""
        matchIndex = 0
    }

    func moveMatch(by step: Int) {
        let next = matchIndex + step
        if matches.indices.contains(next) { matchIndex = next }
    }

    func acceptMatch() {
        let results = matches
        guard let searchDraft, results.indices.contains(matchIndex),
              let recalled = history.recall(results[matchIndex], from: searchDraft) else { return }
        self.searchDraft = nil
        fieldText = recalled
    }

    func cancelSearch() {
        guard let searchDraft else { return }
        self.searchDraft = nil
        fieldText = searchDraft
    }

    func submit() {
        let command = fieldText
        guard !searching, !running, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
            // Keep the native field editor in place when ⌘F changes what it edits.
            TextField(session.searching ? "Find in history" : "Shell command",
                      text: $session.fieldText,
                      prompt: Text(session.searching ? "Find in history" : "grep dalum | wc -l"))
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .help(session.searching ? "Use ↑ and ↓ to browse matches." : "Use ⌘F to search or ↑ and ↓ to browse history.")
                .disabled(session.running)
                .onSubmit {
                    if session.searching { session.acceptMatch() } else { session.submit() }
                }
            if session.searching {
                historySearch
            } else {
                commandActions
            }
        }
        .padding(18)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { editing = true }
        .onChange(of: session.searching) { _, _ in editing = true }
        .onChange(of: session.running) { _, running in if !running { editing = true } }
    }

    @ViewBuilder private var commandActions: some View {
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
            } else {
                Button("Find in History…") { session.beginSearch() }
                    .keyboardShortcut("f", modifiers: .command)
            }
            Spacer()
            Button("Cancel", role: .cancel) { session.close() }
                .keyboardShortcut(.cancelAction)
            Button("Run and Copy") { session.submit() }
                .keyboardShortcut(.defaultAction)
                .disabled(session.running || session.fieldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder private var historySearch: some View {
        let results = session.matches
        if results.indices.contains(session.matchIndex) {
            Text(verbatim: results[session.matchIndex])
                .font(.system(.body, design: .monospaced))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(session.fieldText.isEmpty ? "No commands in history yet." : "No matching commands.")
                .foregroundStyle(.secondary)
        }
        HStack {
            if !results.isEmpty {
                Button { session.moveMatch(by: -1) } label: { Image(systemName: "chevron.up") }
                    .accessibilityLabel("Previous match")
                    .disabled(session.matchIndex == 0)
                Text("\(session.matchIndex + 1) of \(results.count)").monospacedDigit()
                Button { session.moveMatch(by: 1) } label: { Image(systemName: "chevron.down") }
                    .accessibilityLabel("Next match")
                    .disabled(session.matchIndex + 1 == results.count)
            }
            Spacer()
            Button("Cancel") { session.cancelSearch() }
                .keyboardShortcut(.cancelAction)
            Button("Use Command") { session.acceptMatch() }
                .disabled(results.isEmpty)
        }
    }
}
