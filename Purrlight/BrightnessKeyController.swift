import AppKit

/// Local Base uses the built-in backlight first. Only the keyboard fallback needs event access.
@MainActor
final class BrightnessKeyController {
    /// More presses than brightness steps, so the end of the range is always reached.
    /// Extra presses at the limit have no effect.
    static let fullRangePresses = 24
    private static let pressInterval: TimeInterval = 0.02

    private enum Key: Int {
        case up = 2     // NX_KEYTYPE_BRIGHTNESS_UP (IOKit ev_keymap.h)
        case down = 3   // NX_KEYTYPE_BRIGHTNESS_DOWN
    }

    private var pending: [Key] = []
    private var timer: Timer?

    private let backlight: BacklightSession?

    init() {
        #if LOCAL_BACKLIGHT
        backlight = BacklightSession.builtIn()
        #else
        backlight = nil
        #endif
    }

    init(backlight: BacklightSession) { self.backlight = backlight }

    var directAvailable: Bool { backlight?.read() != nil }
    var hasPermission: Bool { CGPreflightPostEventAccess() }

    /// Shows the system permission prompt if access hasn't been decided yet.
    @discardableResult
    func requestPermission() -> Bool { CGRequestPostEventAccess() }

    /// Keyboard steps, not a measured display percentage. 16 selects the upper
    /// endpoint; intermediate levels reset to zero before sending ordinary up keys.
    static let maximumLevel = 16
    static func keySequence(for level: Int) -> [Int] {
        let value = min(maximumLevel, max(0, level))
        if value == maximumLevel { return Array(repeating: Key.up.rawValue, count: fullRangePresses) }
        return Array(repeating: Key.down.rawValue, count: fullRangePresses)
            + Array(repeating: Key.up.rawValue, count: value)
    }

    func setLevel(_ level: Int) -> Bool {
        let clamped = min(Self.maximumLevel, max(0, level))
        if let backlight, backlight.read() != nil,
           backlight.write(Float(clamped) / Float(Self.maximumLevel)) {
            timer?.invalidate()
            timer = nil
            pending.removeAll()
            return true
        }
        return run(Self.keySequence(for: clamped).compactMap(Key.init(rawValue:)))
    }
    func setLowest() -> Bool { setLevel(1) }
    func setHighest() -> Bool { setLevel(Self.maximumLevel) }

    /// Replaces any sequence still in progress. Returns false without permission.
    private func run(_ keys: [Key]) -> Bool {
        guard hasPermission else {
            return false
        }
        pending = keys
        guard timer == nil else { return true }
        let timer = Timer(timeInterval: Self.pressInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.postNext() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        postNext()
        return true
    }

    private func postNext() {
        guard !pending.isEmpty else {
            timer?.invalidate()
            timer = nil
            return
        }
        let key = pending.removeFirst()
        post(key, pressed: true)
        post(key, pressed: false)
    }

    private func post(_ key: Key, pressed: Bool) {
        let state = pressed ? 0xA : 0xB
        let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                       modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                       context: nil, subtype: 8,
                                       data1: (key.rawValue << 16) | (state << 8), data2: -1)
        event?.cgEvent?.post(tap: .cghidEventTap)
    }

    /// Opens Privacy & Security → Accessibility.
    static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Store the pre-idle level once, even if panels are recreated on a display change.
final class BacklightSession {
    let read: () -> Float?
    let write: (Float) -> Bool
    private(set) var saved: Float?

    init(read: @escaping () -> Float?, write: @escaping (Float) -> Bool) {
        self.read = read
        self.write = write
    }

    func dim() {
        guard saved == nil, let value = read(), value > 0, value <= 1 else { return }
        if write(0) { saved = value }
    }

    func restore() {
        guard let value = saved else { return }
        if write(value) { saved = nil }
    }

    deinit { restore() }
}

#if LOCAL_BACKLIGHT
// Local Base only. Never link DisplayServices into the standard distribution.
extension BacklightSession {
    private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (UInt32, Float) -> Int32
    private static let framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    @MainActor static func builtIn() -> BacklightSession? {
        guard let framework,
              let getter = dlsym(framework, "DisplayServicesGetBrightness"),
              let setter = dlsym(framework, "DisplayServicesSetBrightness") else { return nil }
        let get = unsafeBitCast(getter, to: Read.self)
        let set = unsafeBitCast(setter, to: Write.self)
        var target: CGDirectDisplayID?
        return BacklightSession(read: {
            target = NSScreen.screens.compactMap {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            }.first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 }
            var level: Float = 0
            guard let id = target, get(id, &level) == 0 else { return nil }
            return level
        }, write: { value in
            guard let id = target, CGDisplayIsBuiltin(id) != 0 else { return false }
            return set(id, value) == 0
        })
    }
}
#endif
