import AppKit
import Carbon.HIToolbox

@main @MainActor enum ServiceShortcutTests {
    static func main() throws {
        _ = NSApplication.shared
        let filter = ServiceBindings.filter
        let insert = ServiceBindings.insert
        let binding = ExecuteBinding(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | controlKey))
        let original: [String: Any] = [
            "key_equivalent": "@~^l",
            "enabled_context_menu": false,
            "enabled_services_menu": false,
            "presentation_modes": ["ServicesMenu": false, "ContextMenu": false],
            "custom": "keep"
        ]
        let entry = try ServiceShortcutEditor.updatedEntry(service: filter, to: binding, avoiding: [],
                                                           in: [filter: original, insert: ["key_equivalent": "@~^i"]])
        precondition(entry["key_equivalent"] as? String == "@^ ")
        precondition(entry["custom"] as? String == "keep")
        precondition(entry["enabled_context_menu"] as? Bool == false && entry["enabled_services_menu"] as? Bool == true)
        precondition(entry["presentation_modes"] as? [String: Bool] == ["ServicesMenu": true, "ContextMenu": false])

        let empty = try ServiceShortcutEditor.updatedEntry(service: insert, to: binding, avoiding: [], in: [:])
        precondition(empty.count == 1 && empty["key_equivalent"] as? String == "@^ ")
        func mustReject(_ service: String, _ choice: ExecuteBinding, avoiding app: [ExecuteBinding] = [],
                        entries: [String: Any] = [:]) {
            do {
                _ = try ServiceShortcutEditor.updatedEntry(service: service, to: choice, avoiding: app, in: entries)
                fatalError("Unexpectedly accepted a conflicting or invalid Services shortcut.")
            } catch {}
        }
        mustReject(filter, binding, entries: [insert: ["key_equivalent": "^@ "]])
        mustReject(filter, binding, avoiding: [binding])
        mustReject(filter, binding, entries: [filter: "unexpected preference format"])
        mustReject("unknown service", binding)
        mustReject(insert, ExecuteBinding(keyCode: UInt32(kVK_Return), modifiers: UInt32(shiftKey)))
        print("Services shortcut validation, encoding and preference preservation passed.")
    }
}
