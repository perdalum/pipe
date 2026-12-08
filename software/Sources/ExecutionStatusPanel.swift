import AppKit
import SwiftUI

/// A click-through message for a command running while another app owns the keyboard.
@MainActor
final class ExecutionStatusPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private var timer: Task<Void, Never>?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 194, height: 44),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        canHide = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    func start() {
        if let area = NSScreen.main?.visibleFrame {
            setFrameTopLeftPoint(NSPoint(x: area.maxX - frame.width - 20, y: area.maxY - 20))
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.show("Running…", symbol: "hourglass")
        }
    }

    func copied() {
        timer?.cancel()
        show("Copied to clipboard", symbol: "checkmark.circle.fill")
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.orderOut(nil)
        }
    }

    func dismiss() {
        timer?.cancel()
        timer = nil
        orderOut(nil)
    }

    private func show(_ message: String, symbol: String) {
        title = message
        contentView = NSHostingView(rootView:
            Label(message, systemImage: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        )
        orderFrontRegardless()
    }
}
