import Carbon
import Foundation

@MainActor
public final class GlobalHotkeyManager {
    private final class CarbonHandles: @unchecked Sendable {
        var eventHandler: EventHandlerRef?
        var toggleHotKeyRef: EventHotKeyRef?
        var modeHotKeyRef: EventHotKeyRef?

        func releaseAll() {
            if let ref = toggleHotKeyRef {
                UnregisterEventHotKey(ref)
                toggleHotKeyRef = nil
            }
            if let ref = modeHotKeyRef {
                UnregisterEventHotKey(ref)
                modeHotKeyRef = nil
            }
            if let handler = eventHandler {
                RemoveEventHandler(handler)
                eventHandler = nil
            }
        }

        deinit {
            releaseAll()
        }
    }

    private let handles = CarbonHandles()
    private var isRegistered = false

    public var onToggleProxy: (() -> Void)?
    public var onCycleMode: (() -> Void)?

    private static let signature: OSType = 0x54495A49 // 'TIZI'
    private static let toggleId: UInt32 = 1
    private static let modeId: UInt32 = 2

    public init() {}

    public func setEnabled(_ enabled: Bool) {
        if enabled {
            register()
        } else {
            unregister()
        }
    }

    public func register() {
        guard !isRegistered else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return noErr }
            let id = hotKeyID.id
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                manager.handleHotKey(id: id)
            }
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &handles.eventHandler
        )
        guard installStatus == noErr else { return }

        let modifiers = UInt32(controlKey | optionKey)

        // Ctrl + Option + T -> Toggle Proxy
        let toggleHotKeyID = EventHotKeyID(signature: Self.signature, id: Self.toggleId)
        let toggleStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_T),
            modifiers,
            toggleHotKeyID,
            GetApplicationEventTarget(),
            0,
            &handles.toggleHotKeyRef
        )

        // Ctrl + Option + M -> Cycle Routing Mode
        let modeHotKeyID = EventHotKeyID(signature: Self.signature, id: Self.modeId)
        let modeStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_M),
            modifiers,
            modeHotKeyID,
            GetApplicationEventTarget(),
            0,
            &handles.modeHotKeyRef
        )

        if toggleStatus != noErr && modeStatus != noErr {
            handles.releaseAll()
            return
        }
        isRegistered = true
    }

    public func unregister() {
        handles.releaseAll()
        isRegistered = false
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case Self.toggleId:
            onToggleProxy?()
        case Self.modeId:
            onCycleMode?()
        default:
            break
        }
    }
}
