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
    private let onPress: (NSRunningApplication) -> Void
    private var lastAppSwitch: EventTime = 0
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
            Self.log.error("Could not install execute-selection shortcut handler (OSStatus \(status)).")
            return
        }

        let identity = EventHotKeyID(signature: Self.signature, id: 1)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey | cmdKey),
                                         identity, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &registration.hotKey)
        guard result == noErr else {
            Self.log.error("Could not reserve the execute-selection shortcut (OSStatus \(result)).")
            registration.stop()
            return
        }
        // Discard a delayed press that predates a switch to another application.
        registration.activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastAppSwitch = GetCurrentEventTime() }
        }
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
              identity.id == 1 else { return OSStatus(eventNotHandledErr) }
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
