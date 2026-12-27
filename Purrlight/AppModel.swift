import Foundation
import Observation

/// Owns the feature controllers and preferences.
@MainActor
@Observable
final class AppModel {
    let brightness: BrightnessKeyController
    let keepAwake: KeepAwakeController
    let shortcuts: ShortcutManager
    private(set) var lowBrightnessSteps: Int
    private(set) var highBrightnessSteps: Int
    @ObservationIgnored var onOpenFileShelf: (() -> Void)?

    func configureBrightness(low: Int? = nil, high: Int? = nil) {
        if let low { lowBrightnessSteps = min(highBrightnessSteps, max(0, low)) }
        if let high { highBrightnessSteps = max(lowBrightnessSteps, min(BrightnessKeyController.maximumLevel, high)) }
        defaults.set(lowBrightnessSteps, forKey: "lowBrightnessSteps")
        defaults.set(highBrightnessSteps, forKey: "highBrightnessSteps")
    }


    /// Set when a brightness action needed the Accessibility permission.
    private(set) var brightnessNeedsPermission = false
    private(set) var keepAwakeFailed = false

    /// Duration selected in the popover; starts from the saved default each launch.
    var selectedDuration: KeepAwakeDuration {
        didSet { if case .minutes(let value) = selectedDuration { lastFiniteMinutes = value } }
    }
    /// Last finite selection, restored when "until stopped" is turned off.
    private(set) var lastFiniteMinutes = 60

    var keepDisplayAwake: Bool {
        didSet {
            defaults.set(keepDisplayAwake, forKey: Keys.keepDisplayAwake)
            onStatusChange?()
            if !keepAwake.updateDisplayPreference(keepDisplayAwake: keepDisplayAwake) {
                keepAwakeFailed = true
            }
        }
    }

    var quickToggleOnClick: Bool {
        didSet {
            defaults.set(quickToggleOnClick, forKey: Keys.quickToggleOnClick)
            onStatusChange?()
        }
    }

    var activateAtLaunch: Bool { didSet { defaults.set(activateAtLaunch, forKey: "activateAtLaunch") } }
    var activateOnPower: Bool { didSet { defaults.set(activateOnPower, forKey: "activateOnPower") } }
    var stopOnUnplug: Bool { didSet { defaults.set(stopOnUnplug, forKey: "stopOnUnplug") } }
    var stopOnLowBattery: Bool {
        didSet { defaults.set(stopOnLowBattery, forKey: "stopOnLowBattery"); enforceBatteryLimit() }
    }
    var batteryThreshold: Int {
        didSet { defaults.set(batteryThreshold, forKey: "batteryThreshold"); enforceBatteryLimit() }
    }
    var notifyWhenFinished: Bool { didSet { defaults.set(notifyWhenFinished, forKey: "notifyWhenFinished") } }
    var coloredCat: Bool {
        didSet { defaults.set(coloredCat, forKey: "coloredCat"); onStatusChange?() }
    }
    private(set) var powerState: PowerState?
    private(set) var automationMessageKey: String?
    var automationMessage: String? { automationMessageKey.map { L10n.text($0) } }
    @ObservationIgnored private let powerMonitor = PowerMonitor()
    @ObservationIgnored var onTimerFinished: (() -> Void)?

    private(set) var lastDefaultMinutes = 60

    var defaultDuration: KeepAwakeDuration {
        didSet {
            defaults.set(defaultDuration.rawValue, forKey: Keys.defaultDuration)
            if case .minutes(let value) = defaultDuration {
                lastDefaultMinutes = value
                defaults.set(value, forKey: Keys.lastDefaultMinutes)
            }
        }
    }

    /// Called whenever Keep Awake state changes (for the menu bar icon).
    @ObservationIgnored var onStatusChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let quickToggleOnClick = "quickToggleOnClick"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let defaultDuration = "defaultKeepAwakeDuration"
        static let lastDefaultMinutes = "lastDefaultKeepAwakeMinutes"
    }

    init(brightness: BrightnessKeyController? = nil,
         keepAwake: KeepAwakeController? = nil,
         shortcuts: ShortcutManager? = nil,
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initialLow = min(16, max(0, (defaults.object(forKey: "lowBrightnessSteps") as? Int) ?? 1))
        lowBrightnessSteps = initialLow
        highBrightnessSteps = max(initialLow, min(16, max(0, (defaults.object(forKey: "highBrightnessSteps") as? Int) ?? 16)))
        self.brightness = brightness ?? BrightnessKeyController()
        self.keepAwake = keepAwake ?? KeepAwakeController()
        self.shortcuts = shortcuts ?? ShortcutManager(registrar: CarbonHotKeyRegistrar(), defaults: defaults)
        activateAtLaunch = defaults.bool(forKey: "activateAtLaunch")
        activateOnPower = defaults.bool(forKey: "activateOnPower")
        stopOnUnplug = defaults.bool(forKey: "stopOnUnplug")
        stopOnLowBattery = defaults.bool(forKey: "stopOnLowBattery")
        let threshold = defaults.integer(forKey: "batteryThreshold")
        batteryThreshold = [10, 20, 30].contains(threshold) ? threshold : 20
        notifyWhenFinished = defaults.bool(forKey: "notifyWhenFinished")
        coloredCat = defaults.bool(forKey: "coloredCat")
        quickToggleOnClick = defaults.bool(forKey: Keys.quickToggleOnClick)
        keepDisplayAwake = defaults.bool(forKey: Keys.keepDisplayAwake)
        let storedDuration = defaults.object(forKey: Keys.defaultDuration) as? Int
        let duration = storedDuration.flatMap(KeepAwakeDuration.init(rawValue:)) ?? .minutes(60)
        defaultDuration = duration
        let savedFinite = defaults.integer(forKey: Keys.lastDefaultMinutes)
        if case .minutes(let value) = duration {
            lastDefaultMinutes = value
        } else if (1...KeepAwakeDuration.entryMaximum).contains(savedFinite) {
            lastDefaultMinutes = savedFinite
        }
        selectedDuration = duration
        if case .minutes(let value) = duration { lastFiniteMinutes = value }

        self.shortcuts.onAction = { [weak self] action in self?.perform(action) }
        self.keepAwake.onExpired = { [weak self] in
            guard let self, self.notifyWhenFinished else { return }
            self.onTimerFinished?()
        }
        self.keepAwake.onChange = { [weak self] in self?.onStatusChange?() }
    }

    func start() {
        shortcuts.registerAll()
        powerState = PowerState.read()
        powerMonitor.onChange = { [weak self] state in self?.handlePowerChange(state) }
        powerMonitor.start()
        if activateAtLaunch { startKeepAwake(defaultDuration) }
    }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .openFileShelf: onOpenFileShelf?()
        case .brightnessLow: setBrightness(low: true)
        case .brightnessHigh: setBrightness(low: false)
        case .toggleKeepAwake:
            if keepAwake.isActive { stopKeepAwake() } else { startKeepAwake(defaultDuration) }
        }
    }

    // MARK: - Brightness

    func setBrightness(low: Bool) {
        let started = brightness.setLevel(low ? lowBrightnessSteps : highBrightnessSteps)
        brightnessNeedsPermission = !started
    }

    /// Re-checks the permission (e.g. when the popover opens after the user granted it).
    func refreshBrightnessPermission() {
        if brightnessNeedsPermission && brightness.hasPermission { brightnessNeedsPermission = false }
        // Note: macOS ties the permission to this exact build's code signature.
    }

    // MARK: - Keep Awake

    func startKeepAwake(_ duration: KeepAwakeDuration? = nil) {
        if batteryLimitReached {
            automationMessageKey = "Battery limit reached. Connect power to start."
            keepAwakeFailed = false
            return
        }
        automationMessageKey = nil
        let duration = duration ?? selectedDuration
        selectedDuration = duration
        keepAwakeFailed = !keepAwake.start(duration, keepDisplayAwake: keepDisplayAwake)
    }

    func extendKeepAwake() {
        let hadPendingSelection = hasPendingDurationChange
        if keepAwake.extend(by: 15 * 60), !hadPendingSelection, let duration = keepAwake.duration {
            selectedDuration = duration
        }
    }

    /// True while a session runs and the selection differs from it (shows Apply).
    var hasPendingDurationChange: Bool {
        keepAwake.isActive && keepAwake.duration != selectedDuration
    }

    func stopKeepAwake() {
        automationMessageKey = nil
        keepAwake.stop()
        keepAwakeFailed = false
    }

    private var batteryLimitReached: Bool {
        guard stopOnLowBattery, let state = powerState, state.onBattery,
              let percent = state.percentage else { return false }
        return percent <= batteryThreshold
    }

    private func enforceBatteryLimit() {
        guard batteryLimitReached, keepAwake.isActive else { return }
        stopKeepAwake()
        automationMessageKey = "Stopped at the battery limit."
    }

    func handlePowerChange(_ state: PowerState) {
        let previous = powerState
        powerState = state
        enforceBatteryLimit()
        guard let previous else { return }
        if !previous.onBattery && state.onBattery && stopOnUnplug && keepAwake.isActive {
            stopKeepAwake()
            automationMessageKey = "Stopped: power adapter disconnected."
        } else if previous.onBattery && !state.onBattery && activateOnPower && !keepAwake.isActive {
            startKeepAwake(defaultDuration)
        }
    }

    /// Releases everything that affects the system; called when quitting.
    func shutdown() {
        powerMonitor.stop()
        keepAwake.stop()
    }
}
