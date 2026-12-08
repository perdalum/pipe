import AppKit
import ApplicationServices
import OSLog

enum SelectedCommandText {
    private static let log = Logger(subsystem: "local.cli-sidecar.Pipe", category: "Selection")

    private enum ReadError: LocalizedError {
        case unavailable, secure, focusChanged

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "This control could not provide selected text. Try Pipe from the app’s Services menu."
            case .secure:
                return "Pipe cannot read a password field. Select text in another control."
            case .focusChanged:
                return "Keyboard focus changed. Select the text again and retry."
            }
        }
    }

    @MainActor
    static func read(from pid: pid_t) throws -> (text: String, documentURL: URL?) {
        guard pid > 0 else { throw ReadError.unavailable }
        let application = AXUIElementCreateApplication(pid)
        guard let focused = element(kAXFocusedUIElementAttribute, of: application) else {
            throw ReadError.unavailable
        }
        let candidates = try selectionOwners(startingAt: focused)
        var sawEmptySelection = false
        for candidate in candidates {
            guard let text = try selectedText(of: candidate) else { continue }
            if text.isEmpty {
                sawEmptySelection = true
                continue
            }
            let window = element(kAXWindowAttribute, of: focused) ?? element(kAXFocusedWindowAttribute, of: application)
            let url = documentURL(of: window)
            guard let current = element(kAXFocusedUIElementAttribute, of: application),
                  CFEqual(current, focused) else { throw ReadError.focusChanged }
            return (text, url)
        }
        if sawEmptySelection { return ("", nil) }
        throw ReadError.unavailable
    }

    // Services supply text on a pasteboard. Capture the source window before showing Pipe.
    @MainActor
    static func frontmostDocumentURL() -> URL? {
        let workspace = NSWorkspace.shared
        guard AXIsProcessTrusted(), let source = workspace.frontmostApplication,
              source != .current else { return nil }
        let app = AXUIElementCreateApplication(source.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        let focusedWindow = element(kAXFocusedWindowAttribute, of: app)
        let window = focusedWindow ?? element(kAXFocusedUIElementAttribute, of: app).flatMap {
            element(kAXWindowAttribute, of: $0)
        }
        let url = documentURL(of: window)
        guard workspace.frontmostApplication?.processIdentifier == source.processIdentifier else { return nil }
        return url
    }

    private static func documentURL(of window: AXUIElement?) -> URL? {
        guard let window else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.3)
        // Read only the window. Typora’s embedded editor points at its own index.html.
        for key in [kAXDocumentAttribute, kAXURLAttribute] {
            if let url = localFileURL(attribute(key, of: window)) { return url }
        }
        return nil
    }

    static func localFileURL(_ value: Any?) -> URL? {
        let url: URL?
        if let string = value as? String {
            // A literal POSIX path may contain spaces, # or percent escapes of its own.
            url = string.hasPrefix("/") ? URL(fileURLWithPath: string) : URL(string: string)
        } else {
            url = value as? URL
        }
        guard let url, url.isFileURL, url.path.hasPrefix("/"),
              (url.host ?? "").isEmpty || url.host?.lowercased() == "localhost" else { return nil }
        return url
    }

    // The frontmost app supplies the focused element, even when a WebKit helper
    // hosts it. Follow only its ancestors up to its enclosing field or document.
    private static func selectionOwners(startingAt focused: AXUIElement) throws -> [AXUIElement] {
        var node = focused
        var candidates: [AXUIElement] = []
        for _ in 0..<32 {
            guard let role = attribute(kAXRoleAttribute, of: node) as? String else { break }
            log.debug("Focused selection ancestor: \(role, privacy: .public).")
            if attribute(kAXSubroleAttribute, of: node) as? String == kAXSecureTextFieldSubrole {
                throw ReadError.secure
            }
            if role == kAXWindowRole || role == kAXApplicationRole { break }
            candidates.append(node)
            switch role {
            case kAXStaticTextRole, kAXGroupRole, kAXScrollAreaRole,
                 "AXHeading", "AXParagraph", "AXLink":
                guard let parent = element(kAXParentAttribute, of: node) else { return candidates }
                node = parent
            default:
                // Text fields and web areas own their selection. A selection in
                // another field or in the surrounding page is outside this scope.
                return candidates
            }
        }
        return candidates
    }

    private static func selectedText(of node: AXUIElement) throws -> String? {
        var selected: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(node, kAXSelectedTextAttribute as CFString, &selected)
        let direct = selected as? String
        if let direct, !direct.isEmpty { return direct }

        guard let value = attribute(kAXSelectedTextRangeAttribute, of: node) else {
            // WebKit can expose a selection as opaque text markers. Ask it to
            // resolve its selected range without reading the whole web page.
            if let markers = attribute("AXSelectedTextMarkerRange", of: node) {
                var result: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(node, "AXStringForTextMarkerRange" as CFString,
                                                              markers, &result) == .success,
                   let text = result as? String { return text }
            }
            return direct
        }
        guard CFGetTypeID(value) == AXValueGetTypeID() else { throw ReadError.unavailable }
        let rangeValue = value as! AXValue
        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range) else { throw ReadError.unavailable }
        if range.length == 0 { return "" }
        guard range.location >= 0, (1...1_048_576).contains(range.length),
              range.location <= Int.max - range.length else { throw ReadError.unavailable }
        // Fetch only the selected UTF-16 range; AXValue would read the entire document.
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(node, kAXStringForRangeParameterizedAttribute as CFString,
                                                         rangeValue, &result) == .success,
              let text = result as? String, !text.isEmpty else { throw ReadError.unavailable }
        return text
    }

    private static func attribute(_ name: String, of node: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ name: String, of node: AXUIElement) -> AXUIElement? {
        guard let result = attribute(name, of: node),
              CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
}
