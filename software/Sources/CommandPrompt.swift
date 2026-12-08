import AppKit
import SwiftUI

@MainActor
final class CommandSession: ObservableObject {
    @Published var usesCustomHeight = false
    @Published var pathMatches: [String] = []
    @Published var showingShortcuts = false
    @Published var fieldText = "" {
        didSet {
            if fieldText != oldValue, !pathMatches.isEmpty { pathMatches = [] }
            // Return can commit the same text again. Keep the chosen match in that case.
            if searching, fieldText != oldValue { matchIndex = 0 }
        }
    }
    enum Action { case run, preview }
    struct Preview: Identifiable {
        let id = UUID()
        let command: String
        let text: String
        let visibleLines: Int

        init(command: String, text: String) {
            self.command = command
            self.text = text
            visibleLines = 1 + text.utf8.lazy.filter { $0 == 10 }.prefix(15).count
        }
    }
    @Published private(set) var activeAction: Action?
    var running: Bool { activeAction != nil }
    @Published private(set) var lastPreview: Preview?
    @Published private(set) var diagnostic: String?
    private(set) var returnsToSourceOnClose = false
    private(set) var didInsert = false
    let needsDocumentAccess: Bool
    let isQuickCommand: Bool
    var displayedResultToCopy: String? {
        guard isQuickCommand, !running, !searching, !showingShortcuts, !dismissed,
              let text = lastPreview?.text, !text.isEmpty else { return nil }
        return text
    }

    var isInserting: Bool { insertionPasteboard != nil }
    @Published private var searchDraft: String?
    var searching: Bool { searchDraft != nil }
    @Published private(set) var matchIndex = 0
    var matches: [String] { history.matching(fieldText) }

    var close: () -> Void = {}
    var showFailure: (() -> Void)?
    var history = CommandHistory()
    @Published private var input: String
    var canUseSelectionAsCommand: Bool { !input.isEmpty && !isInserting }
    private let insertionPasteboard: NSPasteboard?
    private let runner: ShellRunner
    private var dismissed = false

    init(input: String, insertionPasteboard: NSPasteboard? = nil, isQuickCommand: Bool = false, runner: ShellRunner? = nil,
         needsDocumentAccess: Bool = false) {
        self.needsDocumentAccess = needsDocumentAccess
        self.runner = runner ?? ShellRunner()
        self.isQuickCommand = isQuickCommand
        self.input = input
        self.insertionPasteboard = insertionPasteboard
    }

    func useSelectionAsCommand() {
        guard canUseSelectionAsCommand, !running, !searching else { return }
        fieldText = input
        input = ""
        diagnostic = nil
        lastPreview = nil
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

    func editConfiguration() {
        Task {
            do {
                try await ConfigurationEditor.open(runner.configurationURL)
                returnsToSourceOnClose = true
            } catch {
                diagnostic = "Could not open .piperc. " + error.localizedDescription
            }
        }
    }

    func submit() {
        submit(isQuickCommand ? .preview : .run)
    }

    func submit(_ action: Action) {
        let command = fieldText
        guard !searching, !running, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        history.record(command)
        diagnostic = nil
        activeAction = action

        runner.run(command: command, input: input) { [self] result in
            guard !dismissed else { return }
            activeAction = nil
            switch result {
            case .success(let text):
                if action == .preview {
                    lastPreview = Preview(command: command, text: text)
                } else {
                    deliver(text, to: insertionPasteboard ?? .general)
                }
            case .failure(let error):
                lastPreview = nil
                reportRunFailure(error.localizedDescription)
            }
        }
    }

    private func reportRunFailure(_ message: String) {
        diagnostic = message
        showFailure?()
    }

    func copyDisplayedResult(to clipboard: NSPasteboard = .general) {
        guard let text = displayedResultToCopy else { return }
        deliver(text, to: clipboard)
    }

    private func deliver(_ text: String, to board: NSPasteboard) {
        if isInserting && text.isEmpty {
            reportRunFailure("The command produced no text to insert.")
            return
        }
        board.clearContents()
        guard board.setString(text, forType: .string) else {
            reportRunFailure(isInserting ? "macOS could not return the text for insertion."
                                         : "The command finished, but macOS could not copy the result.")
            return
        }
        if isQuickCommand { returnsToSourceOnClose = true }
        didInsert = isInserting
        close()
    }

    func dismiss() {
        dismissed = true
        runner.cancel()
    }
}

struct CommandPrompt: View {
    @ObservedObject var session: CommandSession
    let shortcut: ExecuteSelectionShortcut
    let quickShortcut: ExecuteSelectionShortcut
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.showingShortcuts {
                ShortcutSettings(shortcut: shortcut, quickShortcut: quickShortcut) { session.showingShortcuts = false }
            } else {
                promptContents
            }
        }
        .padding(18)
        .frame(minWidth: 570, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: session.searching) { _, _ in editing = true }
        .onChange(of: session.running) { _, running in if !running { editing = true } }
    }

    @ViewBuilder private var promptContents: some View {
        // Keep the native field editor in place when ⌘F changes what it edits.
        TextField(session.searching ? "Find in history" : "Shell command",
                  text: $session.fieldText,
                  prompt: Text(session.searching ? "Find in history" : (session.isQuickCommand ? "date" : session.isInserting ? "date -I" : "grep dalum | wc -l")))
            .font(.system(.body, design: .monospaced))
            .textFieldStyle(.roundedBorder)
            .focused($editing)
            .onAppear { DispatchQueue.main.async { editing = true } }
            .onDisappear { editing = false }
            .help(session.searching ? "Use ↑ and ↓ to browse matches." : "Use Tab to complete paths, ⌘F to search, or ↑ and ↓ to browse history.")
            .disabled(session.activeAction == .run)
            .onSubmit {
                if session.searching { session.acceptMatch() } else { session.submit() }
            }
        if session.searching {
            historySearch
        } else {
            if session.needsDocumentAccess {
                Text("Starting in $HOME. To use the document folder, enable Pipe in System Settings → Privacy & Security → Accessibility, then reopen this prompt.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !session.pathMatches.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(session.pathMatches, id: \.self) { name in
                            Text(verbatim: name).font(.system(.body, design: .monospaced))
                        }
                    }
                }
                .frame(height: CGFloat(min(session.pathMatches.count, 6)) * 20)
                .accessibilityLabel("Matching paths")
            }
            HStack {
                if session.canUseSelectionAsCommand {
                    Button("Use Selection as Command (⌘U)") {
                        session.useSelectionAsCommand()
                        editing = true
                    }
                    .keyboardShortcut("u", modifiers: .command)
                    .controlSize(.small)
                    .disabled(session.running)
                    .help("Load the selected text into the prompt. The command will receive empty standard input.")
                }
                Spacer()
                Button("Shortcuts…") { session.showingShortcuts = true }
                    .controlSize(.small)
                    .disabled(session.running)
            }
            commandActions
        }
    }

    @ViewBuilder private var commandActions: some View {
        if let message = session.diagnostic {
            ScrollView {
                Text(message).font(.callout).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 74)
        }
        if let preview = session.lastPreview {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(session.isQuickCommand
                         ? (preview.command == session.fieldText ? "Result" : "Result of previous command")
                         : (preview.command == session.fieldText ? "Preview" : "Preview of previous command"))
                        .font(.headline)
                    Spacer()
                    if session.isQuickCommand {
                        Button("Copy Result") { session.copyDisplayedResult() }
                            .keyboardShortcut(.return, modifiers: .command)
                            .controlSize(.small)
                            .help("Copy the displayed output and return to the previous app (⌘Return)")
                            .disabled(session.displayedResultToCopy == nil)
                    }
                }
                if preview.text.isEmpty {
                    Text("No output").foregroundStyle(.secondary)
                } else {
                    ResultTextView(text: preview.text)
                        .id(preview.id)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: session.usesCustomHeight ? 50 : CGFloat(preview.visibleLines) * 18 + 32,
                               maxHeight: .infinity)
                }
            }
        }
        HStack {
            if session.running {
                ProgressView().controlSize(.small)
                Text("Running…").foregroundStyle(.secondary)
            } else {
                Button("Find in History…") { session.beginSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Edit .piperc…") { session.editConfiguration() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            Spacer()
            Button("Cancel", role: .cancel) { session.close() }
                .keyboardShortcut(.cancelAction)
            if !session.isQuickCommand {
                Button("Preview") { session.submit(.preview) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Preview the full output (⌘Return)")
                    .disabled(session.running || session.fieldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button(session.isQuickCommand ? "Run" : session.isInserting ? "Run and Insert" : "Run and Copy") { session.submit() }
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

/// Each completed run gets a new viewer, initially scrolled to the first line.
private struct ResultTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(usingTextLayoutManager: false)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isEditable = false
        view.isRichText = false
        view.isHorizontallyResizable = true
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                  height: CGFloat.greatestFiniteMagnitude)
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.setAccessibilityLabel("Command output")
        scroll.documentView = view
        view.string = text
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {}
}
