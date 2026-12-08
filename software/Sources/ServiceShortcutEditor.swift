import AppKit
import Carbon.HIToolbox

enum ServiceShortcutEditor {
    private static let domain = "pbs" as CFString
    private static let statusKey = "NSServicesStatus" as CFString

    private struct EditError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    // Services use characters; Carbon's application shortcuts use physical keys.
    // Save the character for this keyboard layout, matching System Settings.
    static func change(service: String, to candidate: ExecuteBinding, avoiding appBindings: [ExecuteBinding]) throws {
        guard !CFPreferencesAppValueIsForced(statusKey, domain) else {
            throw EditError("These Services shortcuts are managed by macOS and cannot be changed here.")
        }
        var latest = try readStatus()
        let entry = try updatedEntry(service: service, to: candidate, avoiding: appBindings, in: latest)
        let previous = latest[service]
        if let old = previous as? NSDictionary, old.isEqual(to: entry) { return }
        // Services are menu shortcuts. A global hotkey would intercept the same
        // physical gesture before the frontmost app can deliver it to its menu.
        var probe: EventHotKeyRef?
        let status = RegisterEventHotKey(candidate.keyCode, candidate.modifiers, EventHotKeyID(signature: 0x50695374, id: 1),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &probe)
        guard status == noErr, let probe else { throw EditError("A global shortcut already uses this combination.") }
        guard UnregisterEventHotKey(probe) == noErr else { throw EditError("macOS could not release the shortcut check.") }

        // Re-read after the availability check, preserving another application's
        // intervening changes and detecting any newly occupied Service shortcut.
        latest = try readStatus()
        let checked = try updatedEntry(service: service, to: candidate, avoiding: appBindings, in: latest)
        let oldEntry = latest[service]
        latest[service] = checked
        CFPreferencesSetAppValue(statusKey, latest as CFDictionary, domain)
        guard CFPreferencesAppSynchronize(domain) else {
            // Discard this pending edit without overwriting an intervening change.
            if var now = CFPreferencesCopyAppValue(statusKey, domain) as? [String: Any],
               let stored = now[service] as? NSDictionary, stored.isEqual(to: checked) {
                now[service] = oldEntry
                CFPreferencesSetAppValue(statusKey, now as CFDictionary, domain)
                _ = CFPreferencesAppSynchronize(domain)
            }
            throw EditError("macOS could not save the Services shortcut.")
        }
        guard let saved = try readStatus()[service] as? NSDictionary, saved.isEqual(to: checked) else {
            throw EditError("The Services shortcut changed during saving. Reopen Shortcuts and try again.")
        }
        NSUpdateDynamicServices()
    }

    private static func readStatus() throws -> [String: Any] {
        guard CFPreferencesAppSynchronize(domain) else { throw EditError("Could not read the macOS Services shortcuts.") }
        guard let value = CFPreferencesCopyAppValue(statusKey, domain) else { return [:] }
        guard let entries = value as? [String: Any] else { throw EditError("Could not read the macOS Services shortcuts.") }
        return entries
    }

    static func updatedEntry(service: String, to candidate: ExecuteBinding, avoiding appBindings: [ExecuteBinding],
                             in entries: [String: Any]) throws -> [String: Any] {
        guard service == ServiceBindings.filter || service == ServiceBindings.insert else {
            throw EditError("Choose a Pipe service.")
        }
        guard candidate.isValid, let key = ExecuteBinding.keys.first(where: { $0.code == candidate.keyCode }) else {
            throw EditError("Choose a key and at least Control, Option, or Command.")
        }
        guard !appBindings.contains(candidate) else { throw EditError("Another Pipe action already uses this shortcut.") }
        for (name, value) in entries where name != service {
            guard let entry = value as? [String: Any], let encoded = entry["key_equivalent"] as? String,
                  let (flags, label) = ServiceBindings.parts(encoded) else { continue }
            if flags == candidate.modifiers && label == key.label {
                throw EditError("Another macOS Service already uses this shortcut.")
            }
        }

        let character: String
        switch candidate.keyCode {
        case UInt32(kVK_Return): character = "\r"
        case UInt32(kVK_Space): character = " "
        default: character = key.label.lowercased()
        }
        guard character.utf16.count == 1 else { throw EditError("Choose a single-character key for the Services shortcut.") }
        let flags = [(cmdKey, "@"), (optionKey, "~"), (controlKey, "^"), (shiftKey, "$")]
        let modifiers = flags.filter { candidate.modifiers & UInt32($0.0) != 0 }.map { $0.1 }.joined()
        guard entries[service] == nil || entries[service] is [String: Any] else {
            throw EditError("Could not read this Service’s existing settings.")
        }
        var entry = entries[service] as? [String: Any] ?? [:]
        entry["key_equivalent"] = modifiers + character
        if entry["enabled_services_menu"] as? Bool == false { entry["enabled_services_menu"] = true }
        if var modes = entry["presentation_modes"] as? [String: Any], modes["ServicesMenu"] as? Bool == false {
            modes["ServicesMenu"] = true
            entry["presentation_modes"] = modes
        }
        return entry
    }
}
