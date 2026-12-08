import AppKit
import Carbon.HIToolbox
import OSLog

@MainActor
final class ExecuteSelectionShortcut {
    private static let signature: OSType = 0x50695365 // PiSe
    private static let log = Logger(subsystem: "local.cli-sidecar.Pipe", category: "ExecuteSelectionShortcut")

    // Carbon keeps a raw context pointer. Retain the registrations until their
    // main-thread cleanup finishes, even if the owner is released on another queue.
    @MainActor
    private final class Registration {
        weak var owner: ExecuteSelectionShortcut?
        var activationObserver: NSObjectProtocol?
        var handler: EventHandlerRef?
        var hotKey: EventHotKeyRef?

        func stop() {
            if let activationObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
                self.activationObserver = nil
            }
            if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
            if let handler {
                RemoveEventHandler(handler)
                self.handler = nil
            }
        }
    }

    private let registration = Registration()
    private let defaults: UserDefaults
    private static let preferenceKey = "executeSelectionBinding"
    private(set) var binding: ExecuteBinding
    var isRegistered: Bool { registration.hotKey != nil }
    private var registrationID: UInt32 = 0
    private let onPress: (NSRunningApplication) -> Void
    private var lastAppSwitch: EventTime = 0
    private var keyIsDown = false

    init(defaults: UserDefaults = .standard, onPress: @escaping (NSRunningApplication) -> Void) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.preferenceKey),
           let saved = try? JSONDecoder().decode(ExecuteBinding.self, from: data), saved.isValid {
            binding = saved
        } else { binding = .standard }
        self.onPress = onPress
        registration.owner = self
    }

    func start() {
        guard registration.handler == nil else { return }
        let keyboard = OSType(kEventClassKeyboard)
        var events = [EventTypeSpec(eventClass: keyboard, eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: keyboard, eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            // This handler is installed on the application's main event target.
            let context = Unmanaged<Registration>.fromOpaque(userData).takeUnretainedValue()
            return MainActor.assumeIsolated {
                context.owner?.handle(event) ?? OSStatus(eventNotHandledErr)
            }
        }, events.count, &events, Unmanaged.passUnretained(registration).toOpaque(), &registration.handler)
        guard status == noErr else {
            Self.log.error("Could not install execute-selection shortcut handler (OSStatus \(status)).")
            return
        }

        do { try reserve(binding) }
        catch { Self.log.error("Execute shortcut unavailable: \(error.localizedDescription)") }
        // Discard a delayed press that predates a switch to another application.
        registration.activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastAppSwitch = GetCurrentEventTime() }
        }
    }

    private struct BindingError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    func change(to candidate: ExecuteBinding) throws {
        guard candidate.isValid else { throw BindingError("Choose a key and at least Control, Option, or Command.") }
        guard registration.hotKey == nil || candidate != binding else { return }
        let key = ExecuteBinding.keys.first { $0.code == candidate.keyCode }?.label
        let conflict = ServiceBindings.read().values.contains { value in
            guard let (flags, label) = ServiceBindings.parts(value) else { return false }
            return flags == candidate.modifiers && label == key
        }
        guard !conflict else { throw BindingError("A macOS Service already uses this shortcut. Choose another combination.") }
        let data = try JSONEncoder().encode(candidate)
        try reserve(candidate)
        binding = candidate
        defaults.set(data, forKey: Self.preferenceKey)
    }

    private func reserve(_ candidate: ExecuteBinding) throws {
        guard registration.handler != nil else { throw BindingError("Pipe could not start its shortcut handler. Relaunch Pipe and try again.") }
        let nextID = registrationID &+ 1
        let identity = EventHotKeyID(signature: Self.signature, id: nextID)
        var newKey: EventHotKeyRef?
        let status = RegisterEventHotKey(candidate.keyCode, candidate.modifiers, identity,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &newKey)
        guard status == noErr, let newKey else { throw BindingError("This shortcut is unavailable. Choose another combination.") }
        // Keep the old binding live until the replacement has been acquired.
        if let old = registration.hotKey, UnregisterEventHotKey(old) != noErr {
            UnregisterEventHotKey(newKey)
            throw BindingError("Pipe could not release the previous shortcut. Relaunch Pipe and try again.")
        }
        registration.hotKey = newKey
        registrationID = nextID
        keyIsDown = false
    }

    func stop() {
        registration.stop()
        keyIsDown = false
    }

    deinit {
        let registration = registration
        Task { @MainActor in registration.stop() }
    }

    private var foregroundSource: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated, app.activationPolicy != .prohibited else { return nil }
        return app
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var identity = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &identity)
        guard status == noErr, registration.hotKey != nil, identity.signature == Self.signature,
              identity.id == registrationID else { return OSStatus(eventNotHandledErr) }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            keyIsDown = false
            return noErr
        }
        guard !keyIsDown else { return noErr }
        guard GetEventTime(event) >= lastAppSwitch, let active = foregroundSource else { return noErr }
        Self.log.debug("Execute shortcut in \(active.bundleIdentifier ?? "unknown", privacy: .public).")
        keyIsDown = true
        onPress(active)
        return noErr
    }
}
