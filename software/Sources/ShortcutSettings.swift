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
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { flags & UInt32($0.0) != 0 }.map { $0.1 }.joined() + key
    }
}

struct ShortcutSettings: View {
    let shortcut: ExecuteSelectionShortcut
    let done: () -> Void
    @State private var draft: ExecuteBinding
    @State private var services = ServiceBindings.read()
    @State private var message: String?

    init(shortcut: ExecuteSelectionShortcut, done: @escaping () -> Void) {
        self.shortcut = shortcut
        self.done = done
        _draft = State(initialValue: shortcut.binding)
        _message = State(initialValue: shortcut.isRegistered ? nil : "The execute shortcut is unavailable. Choose a free combination or press Done to retry.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Global Shortcuts").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                GridRow { Text("Pipe…"); Text(ServiceBindings.display(services[ServiceBindings.filter])) }
                GridRow { Text("Insert Command Output…"); Text(ServiceBindings.display(services[ServiceBindings.insert])) }
            }
            Button("Open Keyboard Settings…") {
                let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts_Services")!
                NSWorkspace.shared.open(url)
            }
            Text("In Keyboard Shortcuts → Services → Text, double-click the shortcut beside either Pipe service and press the new keys.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text("Execute Selected Command").font(.headline)
            HStack {
                ForEach(ExecuteBinding.modifierChoices, id: \.0) { name, flag in
                    Toggle(name, isOn: Binding(get: { draft.modifiers & flag != 0 }, set: { enabled in
                        if enabled { draft.modifiers |= flag } else { draft.modifiers &= ~flag }
                    }))
                }
                Picker("Key", selection: $draft.keyCode) {
                    ForEach(ExecuteBinding.keys) { key in Text(key.label).tag(key.code) }
                }.labelsHidden().accessibilityLabel("Execute shortcut key").frame(width: 84)
            }
            if !draft.isValid { Text("Choose Control, Option, or Command.").font(.callout) }
            if let message { Text(message).font(.callout) }
            HStack {
                Button("Use Default") { draft = .standard }
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Done") {
                    do {
                        try shortcut.change(to: draft)
                        done()
                    } catch { message = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!draft.isValid)
            }
        }
        .onChange(of: draft) { _, _ in message = nil }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            services = ServiceBindings.read()
        }
    }
}
