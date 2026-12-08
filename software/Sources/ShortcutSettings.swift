import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ExecuteBinding: Codable, Equatable {
    var keyCode = UInt32(kVK_ANSI_R)
    var modifiers = UInt32(controlKey | optionKey | cmdKey)

    static let standard = ExecuteBinding()
    static let modifierChoices: [(String, UInt32)] = [
        ("Control", UInt32(controlKey)), ("Option", UInt32(optionKey)),
        ("Shift", UInt32(shiftKey)), ("Command", UInt32(cmdKey))
    ]

    var isValid: Bool {
        let allowed = Self.modifierChoices.reduce(UInt32(0)) { $0 | $1.1 }
        return modifiers & ~allowed == 0 && modifiers & UInt32(controlKey | optionKey | cmdKey) != 0
            && Self.keys.contains { $0.code == keyCode }
    }

    struct Key: Identifiable {
        let code: UInt32
        let label: String
        var id: UInt32 { code }
    }

    // Carbon registers physical keys. Translate printable ones for the active keyboard layout.
    static var keys: [Key] {
        let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData)
        let data = property.map { Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue() }
        var keys: [Key] = []
        if let data, let bytes = CFDataGetBytePtr(data) {
            let keyboard = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            for code in UInt16(0)...UInt16(50) where code != kVK_Return && code != kVK_Tab && code != kVK_Space {
                var state: UInt32 = 0
                var count = 0
                var chars = [UniChar](repeating: 0, count: 8)
                let result = UCKeyTranslate(keyboard, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, chars.count, &count, &chars)
                guard result == noErr, count > 0 else { continue }
                let label = String(utf16CodeUnits: chars, count: count).uppercased()
                keys.append(Key(code: UInt32(code), label: label))
            }
        }
        withExtendedLifetime(layout) {}
        keys.sort { $0.label < $1.label }
        keys += [Key(code: UInt32(kVK_Return), label: "Return"), Key(code: UInt32(kVK_Space), label: "Space")]
        return keys
    }
}

enum ServiceBindings {
    static let filter = "local.cli-sidecar.Pipe - Pipe… - pipeSelection"
    static let insert = "local.cli-sidecar.Pipe - Pipe: Insert Command Output… - insertCommandOutput"

    static func read() -> [String: String] {
        let entries = CFPreferencesCopyAppValue("NSServicesStatus" as CFString, "pbs" as CFString)
            as? [String: [String: Any]] ?? [:]
        return entries.compactMapValues { $0["key_equivalent"] as? String }
    }

    static func parts(_ value: String) -> (UInt32, String)? {
        guard let last = value.last else { return nil }
        var modifiers: UInt32 = 0
        for char in value.dropLast() {
            switch char {
            case "@": modifiers |= UInt32(cmdKey)
            case "^": modifiers |= UInt32(controlKey)
            case "~": modifiers |= UInt32(optionKey)
            case "$": modifiers |= UInt32(shiftKey)
            default: return nil
            }
        }
        if last.isUppercase { modifiers |= UInt32(shiftKey) }
        let label = last == "\r" ? "Return" : last == " " ? "Space" : String(last).uppercased()
        return (modifiers, label)
    }

    static func display(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "Unassigned" }
        guard let (flags, key) = parts(value) else { return value }
        return display(modifiers: flags, key: key)
    }

    static func display(modifiers: UInt32, key: String) -> String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map { $0.1 }.joined() + key
    }
}

private enum ShortcutAction: String, CaseIterable, Identifiable {
    case filter = "Pipe…"
    case insert = "Insert Command Output…"
    case execute = "Execute Selected Command"
    case quick = "Quick Command…"

    var id: Self { self }

    var service: String? {
        switch self {
        case .filter: return ServiceBindings.filter
        case .insert: return ServiceBindings.insert
        case .execute, .quick: return nil
        }
    }

    var defaultBinding: ExecuteBinding {
        switch self {
        case .filter: return ExecuteBinding(keyCode: UInt32(kVK_ANSI_L))
        case .insert: return ExecuteBinding(keyCode: UInt32(kVK_ANSI_I))
        case .execute: return .standard
        case .quick: return ExecuteBinding(keyCode: UInt32(kVK_Space))
        }
    }
}

struct ShortcutSettings: View {
    let shortcut: ExecuteSelectionShortcut
    let quickShortcut: ExecuteSelectionShortcut
    let done: () -> Void
    @State private var services = ServiceBindings.read()
    @State private var editing: ShortcutAction?
    @State private var draft = ExecuteBinding.standard
    @State private var originalServiceValue: String?
    @State private var message: String?

    init(shortcut: ExecuteSelectionShortcut, quickShortcut: ExecuteSelectionShortcut, done: @escaping () -> Void) {
        self.shortcut = shortcut
        self.quickShortcut = quickShortcut
        self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let editing {
                editor(for: editing)
            } else {
                Text("Global Shortcuts").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    ForEach(ShortcutAction.allCases) { action in
                        GridRow {
                            Text(action.rawValue)
                            Text(currentShortcut(action)).monospaced()
                            Button("Edit…") { beginEditing(action) }
                                .accessibilityLabel("Edit " + action.rawValue + " shortcut")
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                }
            }
        }
        .onExitCommand {
            if editing != nil { editing = nil } else { done() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            services = ServiceBindings.read()
        }
    }

    private func appShortcut(_ action: ShortcutAction) -> ExecuteSelectionShortcut {
        action == .quick ? quickShortcut : shortcut
    }

    private func currentShortcut(_ action: ShortcutAction) -> String {
        if let service = action.service { return ServiceBindings.display(services[service]) }
        let manager = appShortcut(action)
        let key = ExecuteBinding.keys.first { $0.code == manager.binding.keyCode }?.label ?? "?"
        let title = ServiceBindings.display(modifiers: manager.binding.modifiers, key: key)
        return manager.isRegistered ? title : title + " (unavailable)"
    }

    private func beginEditing(_ action: ShortcutAction) {
        if let service = action.service {
            services = ServiceBindings.read()
            originalServiceValue = services[service]
            draft = action.defaultBinding
            if let value = originalServiceValue, let (flags, label) = ServiceBindings.parts(value),
               let key = ExecuteBinding.keys.first(where: { $0.label == label }) {
                draft = ExecuteBinding(keyCode: key.code, modifiers: flags)
            }
        } else {
            draft = appShortcut(action).binding
        }
        message = nil
        editing = action
    }

    @ViewBuilder private func editor(for action: ShortcutAction) -> some View {
        Text(action.rawValue).font(.headline)
        Text("Current shortcut: " + currentShortcut(action)).font(.callout).foregroundStyle(.secondary)
        HStack {
            ForEach(ExecuteBinding.modifierChoices, id: \.0) { name, flag in
                Toggle(name, isOn: Binding(get: { draft.modifiers & flag != 0 }, set: { enabled in
                    if enabled { draft.modifiers |= flag } else { draft.modifiers &= ~flag }
                }))
            }
            Picker("Key", selection: $draft.keyCode) {
                ForEach(ExecuteBinding.keys) { key in Text(key.label).tag(key.code) }
            }.labelsHidden().accessibilityLabel("Shortcut key").frame(width: 84)
        }
        if !draft.isValid { Text("Choose Control, Option, or Command.").font(.callout) }
        if let message { Text(message).font(.callout) }
        HStack {
            Button("Use Default") { draft = action.defaultBinding }
            Spacer()
            Button("Cancel") { editing = nil }.keyboardShortcut(.cancelAction)
            Button("Save") { save(action) }.keyboardShortcut(.defaultAction).disabled(!draft.isValid)
        }
        .onChange(of: draft) { _, _ in message = nil }
    }

    private func save(_ action: ShortcutAction) {
        do {
            if let service = action.service {
                guard ServiceBindings.read()[service] == originalServiceValue else {
                    message = "This shortcut changed while you were editing. Cancel and open it again."
                    return
                }
                try ServiceShortcutEditor.change(service: service, to: draft, avoiding: [shortcut.binding, quickShortcut.binding])
                services = ServiceBindings.read()
            } else {
                let other: ShortcutAction = action == .quick ? .execute : .quick
                guard draft != appShortcut(other).binding else {
                    message = other.rawValue + " already uses this shortcut."
                    return
                }
                try appShortcut(action).change(to: draft)
            }
            editing = nil
        } catch { message = error.localizedDescription }
    }
}
