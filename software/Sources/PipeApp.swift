import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

@main
@MainActor
enum PipeApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = PipeDelegate()
        app.delegate = delegate
        // Shell syntax needs literal quotes and double hyphens.
        UserDefaults.standard.register(defaults: [
            "NSAutomaticQuoteSubstitutionEnabled": false,
            "NSAutomaticDashSubstitutionEnabled": false,
            "NSAutomaticTextReplacementEnabled": false
        ])
        withExtendedLifetime(delegate) { app.run() }
    }
}

// This panel borrows keyboard focus while the source app stays active.
private final class CommandPanel: NSPanel {
    weak var commandSession: CommandSession?
    private var completionTask: Task<Void, Never>?
    private var lastTab: (text: String, caret: Int)?
    private var showMatches = false

    private func resetCompletion() {
        completionTask?.cancel()
        completionTask = nil
        lastTab = nil
        showMatches = false
        if commandSession?.pathMatches.isEmpty == false { commandSession?.pathMatches = [] }
    }

    private func completePath(in editor: NSTextView, session: CommandSession) -> Bool {
        let text = editor.string
        let selection = editor.selectedRange()
        guard selection.length == 0, let cursor = Range(selection, in: text)?.lowerBound,
              let path = PathCompletion(beforeCaret: text[..<cursor]) else { return false }

        if lastTab?.text == text && lastTab?.caret == selection.location {
            showMatches = true
            if completionTask != nil { return true }
        } else {
            resetCompletion()
        }
        lastTab = (text, selection.location)
        // A mounted directory may be slow. Only apply the result to the original draft and caret.
        let runner = session.runner
        completionTask = Task { [weak self, weak editor, weak session] in
            let result = await Task.detached(priority: .userInitiated) {
                path.lookup(workingDirectory: runner.workingDirectory)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.completionTask = nil
            guard let editor, let session, self.firstResponder === editor, self.isVisible,
                  !session.searching, !session.running, !session.showingShortcuts,
                  editor.string == text, editor.selectedRange() == selection else { self.resetCompletion(); return }
            guard let result else { self.resetCompletion(); NSSound.beep(); return }
            if !result.insertion.isEmpty {
                // Consume an existing continuation at the caret (e.g. Dow|nloads/).
                let following = text[cursor...]
                let overlap = zip(result.insertion, following).prefix { $0 == $1 }.count
                let end = text.index(cursor, offsetBy: overlap)
                editor.insertText(result.insertion, replacementRange: NSRange(cursor..<end, in: text))
            }
            if result.matches.count > 1 {
                self.lastTab = (editor.string, editor.selectedRange().location)
                if self.showMatches || path.listsDirectory { session.pathMatches = result.matches }
            } else {
                self.resetCompletion()
            }
        }
        return true
    }

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Route prompt shortcuts before the field editor interprets Return as Run and Copy.
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           let session = commandSession, !session.showingShortcuts, !session.searching {
            switch event.charactersIgnoringModifiers {
            case "\r", "\u{3}":
                if session.isQuickCommand { session.copyDisplayedResult() }
                else { session.submit(.preview) }
                return true
            case "," where !session.running:
                session.editConfiguration()
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        let plainTab = event.type == .keyDown && event.charactersIgnoringModifiers == "\t"
            && event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty
        if (event.type == .keyDown && !plainTab) || event.type == .leftMouseDown { resetCompletion() }
        // The native field editor handles arrow keys before the SwiftUI view sees them.
        // Leave selection shortcuts and input-method composition to the editor.
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
              let editor = firstResponder as? NSTextView, editor.isFieldEditor, !editor.hasMarkedText(),
              let session = commandSession, !session.showingShortcuts, !session.running else {
            super.sendEvent(event)
            return
        }
        if session.searching {
            switch event.specialKey {
            case .upArrow: session.moveMatch(by: -1)
            case .downArrow: session.moveMatch(by: 1)
            default: super.sendEvent(event)
            }
            return
        }
        if plainTab {
            if completePath(in: editor, session: session) { return }
            resetCompletion()
        }
        let recalled: String?
        switch event.specialKey {
        case .upArrow: recalled = session.history.older(from: editor.string)
        case .downArrow: recalled = session.history.newer(from: editor.string)
        default:
            super.sendEvent(event)
            return
        }
        if let recalled {
            let wholeField = NSRange(location: 0, length: (editor.string as NSString).length)
            editor.insertText(recalled, replacementRange: wholeField)
        }
    }
}

@MainActor
final class PipeDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var executionStatus: ExecutionStatusPanel?
    private var heightBeforeLiveResize: CGFloat?
    private var window: NSWindow?
    private var session: CommandSession?
    private var sourceApplication: NSRunningApplication?
    private lazy var executionShortcut = ExecuteSelectionShortcut { [weak self] app in
        self?.runFrontmostSelection(in: app)
    }

    private let settingUpShortcuts = CommandLine.arguments.contains("--setup-shortcut")
        || CommandLine.arguments.contains("--setup-typora-shortcut")

    private lazy var quickShortcut = ExecuteSelectionShortcut(kind: .quick) { [weak self] source in
        self?.openQuickCommand(from: source)
    }

    private func openQuickCommand(from source: NSRunningApplication? = nil) {
        guard !showCurrentCommand() else { return }
        showPrompt(CommandSession(input: "", isQuickCommand: true), from: source)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // AppKit sends this for an ordinary launch with no document.
        let launchReason = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: UInt32(keyAEPropData))?.enumCodeValue
        guard !settingUpShortcuts, launchReason != UInt32(keyAELaunchedAsLogInItem),
              launchReason != UInt32(keyAELaunchedAsServiceItem) else { return false }
        openQuickCommand()
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openQuickCommand()
        return false // We have handled the reopen, including an existing draft.
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appMenu = NSMenu(title: "Pipe")
        appMenu.addItem(withTitle: "Quit Pipe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Pipe", action: nil, keyEquivalent: "").submenu = appMenu

        // The text field's standard editing shortcuts travel through the responder chain.
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"),
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
        NSApp.servicesProvider = self
        executionShortcut.start()
        quickShortcut.start()
        if settingUpShortcuts {
            do {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } catch {
                NSLog("Pipe could not register as a login item: %@", error.localizedDescription)
            }
            _ = requestAccessibilityIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        executionShortcut.stop()
        quickShortcut.stop()
    }

    private func requestAccessibilityIfNeeded() -> Bool {
        if AXIsProcessTrusted() { return true }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    private func runFrontmostSelection(in app: NSRunningApplication) {
        guard !showCurrentCommand(), requestAccessibilityIfNeeded() else { return }
        let pid = app.processIdentifier
        do {
            let selection = try SelectedCommandText.read(from: pid)
            // Focus may move while the source app responds to the Accessibility request.
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            guard !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            execute(selection.text, documentURL: selection.documentURL, showStatus: true)
        } catch {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    @objc(pipeSelection:userData:error:)
    func pipeSelection(_ board: NSPasteboard, userData: String?,
                       error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !showCurrentCommand() else {
            error.pointee = "Finish or cancel the open Pipe command first."
            return
        }
        // Services owns this pasteboard. Capture the selection before returning.
        guard let input = board.string(forType: .string) else {
            error.pointee = "Select plain text and invoke Pipe again."
            return
        }
        let runner = ShellRunner(documentURL: SelectedCommandText.frontmostDocumentURL())
        showPrompt(CommandSession(input: input, runner: runner, needsDocumentAccess: !AXIsProcessTrusted()))
    }

    @objc(executeSelectedCommand:userData:error:)
    func executeSelectedCommand(_ board: NSPasteboard, userData: String?,
                                error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !showCurrentCommand() else {
            error.pointee = "Finish or cancel the current Pipe command first."
            return
        }
        guard let command = board.string(forType: .string),
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = "Select a shell command and invoke Pipe again."
            return
        }
        execute(command, documentURL: SelectedCommandText.frontmostDocumentURL())
    }

    private func execute(_ command: String, documentURL: URL?, showStatus: Bool = false) {
        executionStatus?.dismiss()
        let status = showStatus ? ExecutionStatusPanel() : nil
        executionStatus = status
        let session = CommandSession(input: command, runner: ShellRunner(documentURL: documentURL))
        session.useSelectionAsCommand()
        self.session = session
        // The background session closes only after the pasteboard accepts its result.
        session.close = { [weak self] in
            status?.copied()
            self?.session = nil
        }
        session.showFailure = { [weak self] in _ = self?.showCurrentCommand() }
        status?.start()
        session.submit()
    }

    // Invoking Pipe again during a direct run exposes its progress and Cancel button.
    private func showCurrentCommand() -> Bool {
        guard let session else { return false }
        if let window { window.makeKeyAndOrderFront(nil) }
        else { showPrompt(session) }
        return true
    }

    @objc(insertCommandOutput:userData:error:)
    func insertCommandOutput(_ board: NSPasteboard, userData: String?,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !showCurrentCommand() else {
            error.pointee = "Finish or cancel the open Pipe command first."
            return
        }
        let runner = ShellRunner(documentURL: SelectedCommandText.frontmostDocumentURL())
        let session = CommandSession(input: "", insertionPasteboard: board, runner: runner,
                                     needsDocumentAccess: !AXIsProcessTrusted())
        let panel = showPrompt(session)
        // A return-valued Service must finish writing before its callback returns.
        // End the modal session shortly before the 15-minute timeout in Info.plist.
        let timeout = Timer(timeInterval: 890, repeats: false) { [weak panel] _ in
            MainActor.assumeIsolated { panel?.close() }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        NSApp.runModal(for: panel)
        timeout.invalidate()
        if !session.didInsert { error.pointee = "Pipe insertion cancelled." }
    }

    @discardableResult
    private func showPrompt(_ session: CommandSession, from source: NSRunningApplication? = nil) -> CommandPanel {
        // A failure or an explicit request to inspect the running command opens the prompt.
        executionStatus?.dismiss()
        executionStatus = nil
        session.showFailure = nil
        sourceApplication = source ?? NSWorkspace.shared.frontmostApplication
        self.session = session
        let window = CommandPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.commandSession = session
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        self.window = window
        window.title = session.isQuickCommand ? "Pipe — Quick Command" : "Pipe"
        window.isReleasedWhenClosed = false
        window.delegate = self
        session.close = { [weak window] in window?.close() }
        window.contentViewController = NSHostingController(rootView: CommandPrompt(session: session, shortcut: executionShortcut, quickShortcut: quickShortcut))
        window.center()
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window, let session, !session.usesCustomHeight else { return }
        // Relax the automatic output height so the first drag can also shrink the panel.
        heightBeforeLiveResize = window.frame.height
        session.usesCustomHeight = true
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if let heightBeforeLiveResize, let window, window.frame.height == heightBeforeLiveResize {
            session?.usesCustomHeight = false
        }
        heightBeforeLiveResize = nil
    }

    func windowWillClose(_ notification: Notification) {
        heightBeforeLiveResize = nil
        if let window, NSApp.modalWindow === window { NSApp.stopModal() }
        let returnToApp = session?.returnsToSourceOnClose == true ? sourceApplication : nil
        session?.dismiss()
        sourceApplication = nil
        session = nil
        window = nil
        // A window can still be activated explicitly. Hiding after AppKit has
        // finished closing it returns that activation to the previous app.
        DispatchQueue.main.async { [weak self] in
            guard self?.session == nil else { return }
            if NSApp.isActive { NSApp.hide(nil) }
            if let returnToApp, returnToApp != .current, !returnToApp.isActive { returnToApp.activate(options: []) }
        }
    }
}
