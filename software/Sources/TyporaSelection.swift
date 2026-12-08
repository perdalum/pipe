import AppKit
import ApplicationServices

enum TyporaSelection {
    private enum ReadError: LocalizedError {
        case editorUnavailable, noSelection, unreadable

        var errorDescription: String? {
            switch self {
            case .editorUnavailable: return "Place the cursor in a Typora document and select the command to run."
            case .noSelection: return "Select the command text in Typora first."
            case .unreadable: return "Typora could not provide the selected text. Select it again and retry."
            }
        }
    }

    @MainActor
    static func read(from pid: pid_t) throws -> String {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier == "abnerworks.Typora", let bundleURL = app.bundleURL else {
            throw ReadError.editorUnavailable
        }
        let editorPage = bundleURL.appendingPathComponent("Contents/Resources/TypeMark/index.html").standardizedFileURL
        let application = AXUIElementCreateApplication(pid)
        guard var node = element(kAXFocusedUIElementAttribute, of: application) else {
            throw ReadError.editorUnavailable
        }

        // WebKit can focus a paragraph inside the editor. Only walk up its own
        // ancestry; never search other controls or windows for a stale selection.
        var candidates: [AXUIElement] = []
        for _ in 0..<8 {
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == pid else { break }
            let role = attribute(kAXRoleAttribute, of: node) as? String
            let subrole = attribute(kAXSubroleAttribute, of: node) as? String
            guard subrole != kAXSecureTextFieldSubrole, subrole != kAXSearchFieldSubrole else { break }
            let domID = attribute("AXDOMIdentifier", of: node) as? String
            candidates.append(node)
            let isEditor = role == kAXTextAreaRole || domID == "write" || domID == "typora-source"
            let isEditorPage = candidates.count == 1 && role == "AXWebArea"
                && (attribute(kAXURLAttribute, of: node) as? URL)?.standardizedFileURL == editorPage
            if isEditor || isEditorPage {
                for candidate in candidates {
                    if let text = try selectedText(of: candidate) { return text }
                }
                throw ReadError.unreadable
            }
            guard role == kAXTextFieldRole || role == kAXStaticTextRole || role == kAXGroupRole,
                  let parent = element(kAXParentAttribute, of: node) else { break }
            node = parent
        }
        throw ReadError.editorUnavailable
    }

    private static func selectedText(of node: AXUIElement) throws -> String? {
        if let text = attribute(kAXSelectedTextAttribute, of: node) as? String, !text.isEmpty { return text }
        guard let value = attribute(kAXSelectedTextRangeAttribute, of: node),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let rangeValue = value as! AXValue
        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range),
              range.location >= 0, (0...1_048_576).contains(range.length), range.location <= Int.max - range.length
        else { throw ReadError.unreadable }
        guard range.length > 0 else { throw ReadError.noSelection }
        // Request this UTF-16 range from the control, without fetching AXValue
        // (which would return the complete document).
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(node, kAXStringForRangeParameterizedAttribute as CFString,
                                                         rangeValue, &result) == .success,
              let text = result as? String, !text.isEmpty else { return nil }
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
