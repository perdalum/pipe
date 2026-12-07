import AppKit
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

@MainActor
final class PipeDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var session: CommandSession?
    private var sourceApp: NSRunningApplication?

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
    }

    @objc(pipeSelection:userData:error:)
    func pipeSelection(_ board: NSPasteboard, userData: String?,
                       error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard session == nil else {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
            error.pointee = "Finish or cancel the open Pipe command first."
            return
        }
        // Services owns this pasteboard. Capture the selection before returning.
        guard let input = board.string(forType: .string) else {
            error.pointee = "Select plain text and invoke Pipe again."
            return
        }
        sourceApp = NSWorkspace.shared.frontmostApplication
        let session = CommandSession(input: input)
        self.session = session
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        self.window = window
        window.title = "Pipe"
        window.isReleasedWhenClosed = false
        window.delegate = self
        session.close = { [weak window] in window?.close() }
        window.contentViewController = NSHostingController(rootView: CommandPrompt(session: session))
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        session?.dismiss()
        session = nil
        window = nil
        if NSApp.isActive, let sourceApp, sourceApp != .current {
            NSApp.yieldActivation(to: sourceApp)
            sourceApp.activate(options: [])
        }
        sourceApp = nil
    }
}
