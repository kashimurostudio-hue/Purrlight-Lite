import Carbon.HIToolbox

/// Registers specific global hotkeys via the Carbon Event Manager.
/// Does not monitor general keyboard input and needs no extra permissions.
protocol HotKeyRegistering: AnyObject {
    var onPress: ((UInt32) -> Void)? { get set }
    func register(keyCode: UInt32, carbonModifiers: UInt32, id: UInt32) -> Bool
    func unregister(id: UInt32)
}

final class CarbonHotKeyRegistrar: HotKeyRegistering {
    private static let signature: OSType = 0x4250_4C54 // "BPLT"
    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    var onPress: ((UInt32) -> Void)?

    init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let registrar = Unmanaged<CarbonHotKeyRegistrar>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            DispatchQueue.main.async { registrar.onPress?(id) }
            return noErr
        }, 1, &eventType, context, &handlerRef)
    }

    deinit {
        hotKeys.values.forEach { UnregisterEventHotKey($0) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    func register(keyCode: UInt32, carbonModifiers: UInt32, id: UInt32) -> Bool {
        unregister(id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, carbonModifiers,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        hotKeys[id] = ref
        return true
    }

    func unregister(id: UInt32) {
        if let ref = hotKeys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }
}
