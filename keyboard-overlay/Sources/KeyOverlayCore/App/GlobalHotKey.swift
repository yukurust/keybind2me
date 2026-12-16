import Carbon.HIToolbox
import Foundation

public enum HotKeyAction: String, CaseIterable, Equatable, Sendable {
    case toggleCornixHIDMonitoring
    case previousLayer
    case nextLayer

    public var title: String {
        switch self {
        case .toggleCornixHIDMonitoring: return "Cornix HID 監視の ON/OFF"
        case .previousLayer: return "前のレイヤー"
        case .nextLayer: return "次のレイヤー"
        }
    }
}

public struct HotKeySpec: Equatable, Sendable {
    public let action: HotKeyAction
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let displayString: String

    public init(action: HotKeyAction, keyCode: UInt32, modifiers: UInt32, displayString: String) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayString = displayString
    }
}

public enum HotKeyCatalog {
    /// Global shortcuts registered with Carbon `RegisterEventHotKey`.
    /// ⌃⌥⌘H = toggle Cornix HID monitoring, ⌃⌥⌘, = previous layer, ⌃⌥⌘. = next layer.
    public static let specs: [HotKeySpec] = [
        HotKeySpec(
            action: .toggleCornixHIDMonitoring,
            keyCode: UInt32(kVK_ANSI_H),
            modifiers: UInt32(controlKey | optionKey | cmdKey),
            displayString: "⌃⌥⌘H"
        ),
        HotKeySpec(
            action: .previousLayer,
            keyCode: UInt32(kVK_ANSI_Comma),
            modifiers: UInt32(controlKey | optionKey | cmdKey),
            displayString: "⌃⌥⌘,"
        ),
        HotKeySpec(
            action: .nextLayer,
            keyCode: UInt32(kVK_ANSI_Period),
            modifiers: UInt32(controlKey | optionKey | cmdKey),
            displayString: "⌃⌥⌘."
        )
    ]

    public static func spec(forAction action: HotKeyAction) -> HotKeySpec? {
        specs.first { $0.action == action }
    }

    public static func action(forHotKeyID id: UInt32) -> HotKeyAction? {
        guard id >= 1, Int(id) <= specs.count else { return nil }
        return specs[Int(id) - 1].action
    }
}

/// Registers application-wide Carbon hotkeys. These work while KeyOverlay is a
/// background menu bar app and do not require Accessibility permission.
@MainActor
public final class GlobalHotKeyManager {
    public var onAction: ((HotKeyAction) -> Void)?
    public private(set) var registrationStatus: String = "未登録"
    public private(set) var registeredActions: [HotKeyAction] = []

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private static let signature: OSType = 0x4B594F56 // 'KYOV'

    public init() {}

    public func start() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            keyoverlayHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard installStatus == noErr else {
            registrationStatus = "ホットキーハンドラ登録失敗 (\(installStatus))"
            return
        }
        var failures = 0
        for (index, spec) in HotKeyCatalog.specs.enumerated() {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: GlobalHotKeyManager.signature, id: UInt32(index + 1))
            let status = RegisterEventHotKey(
                spec.keyCode,
                spec.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
                registeredActions.append(spec.action)
            } else {
                failures += 1
            }
        }
        if failures == 0 {
            registrationStatus = "登録済み (\(registeredActions.count) 件)"
        } else {
            registrationStatus = "一部登録 (\(registeredActions.count)/\(HotKeyCatalog.specs.count))"
        }
    }

    public func stop() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registeredActions.removeAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        registrationStatus = "未登録"
    }

    fileprivate func dispatch(hotKeyID: UInt32) {
        guard let action = HotKeyCatalog.action(forHotKeyID: hotKeyID) else { return }
        onAction?(action)
    }
}

private func keyoverlayHotKeyHandler(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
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
    guard status == noErr else { return status }
    let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    let id = hotKeyID.id
    Task { @MainActor in
        manager.dispatch(hotKeyID: id)
    }
    return noErr
}
