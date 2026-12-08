import AppKit
import Carbon.HIToolbox
import OSLog

@MainActor
final class TyporaShortcut {
    private static let bundleID = "abnerworks.Typora"
    private static let signature: OSType = 0x50695479 // PiTy
    private static let log = Logger(subsystem: "local.cli-sidecar.Pipe", category: "TyporaShortcut")

    // Carbon keeps a raw context pointer. Retain the registrations until their
    // main-thread cleanup finishes, even if the owner is released on another queue.
    @MainActor
    private final class Registration {
        weak var owner: TyporaShortcut?
        var observers: [NSObjectProtocol] = []
        var handler: EventHandlerRef?
        var hotKey: EventHotKeyRef?

        func unregister() {
            if let hotKey {
                let status = UnregisterEventHotKey(hotKey)
                if status != noErr {
                    log.error("Could not release the Typora shortcut (OSStatus \(status)).")
                }
                self.hotKey = nil
            }
        }

        func stop() {
            let center = NSWorkspace.shared.notificationCenter
            for observer in observers { center.removeObserver(observer) }
            observers.removeAll()
            unregister()
            if let handler {
                RemoveEventHandler(handler)
                self.handler = nil
            }
        }
    }

    private let registration = Registration()
    private let onPress: (NSRunningApplication) -> Void
    private var registeredPID: pid_t?
    private var generation: UInt32 = 0
    private var keyIsDown = false

    init(onPress: @escaping (NSRunningApplication) -> Void) {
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
            Self.log.error("Could not install Typora shortcut handler (OSStatus \(status)).")
            return
        }

        let center = NSWorkspace.shared.notificationCenter
        registration.observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateRegistration() }
        })
        registration.observers.append(center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app.processIdentifier == self.registeredPID else { return }
                self.unregister()
            }
        })
        updateRegistration()
    }

    func stop() {
        registration.stop()
        registeredPID = nil
        keyIsDown = false
    }

    deinit {
        let registration = registration
        Task { @MainActor in registration.stop() }
    }

    private func updateRegistration() {
        guard registration.handler != nil else { return }
        let active = NSWorkspace.shared.frontmostApplication
        guard let active, active.bundleIdentifier == Self.bundleID else {
            unregister()
            return
        }
        guard registeredPID != active.processIdentifier else { return }
        unregister()
        // A newly focused Typora gets a new ID so presses queued before a focus
        // change cannot act on a different selection or process after refocusing.
        generation &+= 1
        let identity = EventHotKeyID(signature: Self.signature, id: generation)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey | cmdKey),
                                         identity, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &registration.hotKey)
        guard status == noErr else {
            Self.log.error("Could not reserve the Typora shortcut (OSStatus \(status)).")
            return
        }
        registeredPID = active.processIdentifier
    }

    private func unregister() {
        registration.unregister()
        registeredPID = nil
        keyIsDown = false
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var identity = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &identity)
        guard status == noErr, registration.hotKey != nil, identity.signature == Self.signature,
              identity.id == generation else { return OSStatus(eventNotHandledErr) }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            keyIsDown = false
            return noErr
        }
        guard !keyIsDown else { return noErr }
        guard let active = NSWorkspace.shared.frontmostApplication, active.bundleIdentifier == Self.bundleID,
              active.processIdentifier == registeredPID else {
            updateRegistration()
            return noErr
        }
        keyIsDown = true
        onPress(active)
        return noErr
    }
}
