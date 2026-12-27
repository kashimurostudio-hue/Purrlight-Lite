import AppKit
import IOKit.pwr_mgt
import Observation

/// A Keep Awake duration: an exact number of minutes, or open-ended.
enum KeepAwakeDuration: Hashable {
    case minutes(Int)
    case untilStopped

    /// Range covered by the drag track; exact entry allows up to `entryMaximum`.
    static let trackRange = 1...720
    static let entryMaximum = 99 * 60 + 59

    /// Stored as minutes, with 0 meaning "until stopped" (compatible with earlier versions).
    init?(rawValue: Int) {
        if rawValue == 0 { self = .untilStopped }
        else if (1...Self.entryMaximum).contains(rawValue) { self = .minutes(rawValue) }
        else { return nil }
    }

    var rawValue: Int {
        switch self {
        case .minutes(let value): value
        case .untilStopped: 0
        }
    }

    /// Length in seconds, or `nil` for an open-ended session.
    var interval: TimeInterval? {
        switch self {
        case .minutes(let value): TimeInterval(value * 60)
        case .untilStopped: nil
        }
    }

    var title: String {
        switch self {
        case .minutes(let value): Self.format(minutes: value)
        case .untilStopped: L10n.text("Until stopped")
        }
    }

    /// English duration text, consistent with the application interface.
    static func format(minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.current.locale
        formatter.calendar = calendar
        formatter.allowedUnits = minutes >= 60 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)"
    }

    // MARK: Nonlinear track mapping (logarithmic: short durations get most of the track)

    static func trackPosition(forMinutes minutes: Int) -> Double {
        let clamped = min(max(minutes, trackRange.lowerBound), trackRange.upperBound)
        return log(Double(clamped)) / log(Double(trackRange.upperBound))
    }

    static func minutes(atTrackPosition position: Double) -> Int {
        let t = min(max(position, 0), 1)
        let value = Int(pow(Double(trackRange.upperBound), t).rounded())
        return min(max(value, trackRange.lowerBound), trackRange.upperBound)
    }

    /// Keyboard / VoiceOver adjustment step for a given duration.
    static func step(forMinutes minutes: Int) -> Int {
        minutes < 60 ? 1 : (minutes < 180 ? 5 : 15)
    }
}

/// Creates and releases the power assertion. Abstracted for unit tests.
protocol SleepAssertion: AnyObject {
    /// Acquires (or switches to) the requested kind of assertion.
    func acquire(keepDisplayAwake: Bool) -> Bool
    func release()
}

/// IOPM assertions: idle *system* sleep is prevented by default; with
/// `keepDisplayAwake`, idle *display* sleep is prevented too.
final class PowerAssertion: SleepAssertion {
    private var assertionID: IOPMAssertionID = 0
    private var heldDisplayType: Bool?

    func acquire(keepDisplayAwake: Bool) -> Bool {
        if heldDisplayType == keepDisplayAwake { return true }
        let type = keepDisplayAwake ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Purrlight Keep Awake" as CFString, &newID)
        guard result == kIOReturnSuccess else { return false }
        release()                      // replace the previous kind only after success
        assertionID = newID
        heldDisplayType = keepDisplayAwake
        return true
    }

    func release() {
        guard heldDisplayType != nil else { return }
        IOPMAssertionRelease(assertionID)
        heldDisplayType = nil
    }

    deinit { release() }
}

/// Timed or open-ended Keep Awake. Deadlines use a monotonic clock that keeps
/// counting during sleep and ignores wall-clock changes.
@MainActor
@Observable
final class KeepAwakeController {
    private(set) var isActive = false
    private(set) var duration: KeepAwakeDuration?
    /// Monotonic deadline, or `nil` while inactive or for "until stopped".
    private(set) var deadline: TimeInterval?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onExpired: (() -> Void)?
    @ObservationIgnored private let assertion: SleepAssertion
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    init(assertion: SleepAssertion = PowerAssertion(),
         now: @escaping () -> TimeInterval = KeepAwakeController.monotonicNow) {
        self.assertion = assertion
        self.now = now
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkExpiration() }
        }
    }

    deinit {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        timer?.invalidate()
    }

    nonisolated static func monotonicNow() -> TimeInterval {
        // CLOCK_MONOTONIC on Darwin continues to advance while the system sleeps.
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    var remaining: TimeInterval? {
        deadline.map { max(0, $0 - now()) }
    }

    /// Starts a session, or restarts it from now with a new duration.
    /// Returns false if the power assertion could not be created.
    @discardableResult
    func start(_ duration: KeepAwakeDuration, keepDisplayAwake: Bool) -> Bool {
        guard assertion.acquire(keepDisplayAwake: keepDisplayAwake) else {
            if !isActive { stop() }      // an active session keeps its previous assertion
            return false
        }
        isActive = true
        self.duration = duration
        deadline = duration.interval.map { now() + $0 }
        scheduleTimer()
        onChange?()
        return true
    }

    /// Adds time to the actual deadline, without reacquiring the power assertion.
    @discardableResult
    func extend(by seconds: TimeInterval) -> Bool {
        guard isActive, let deadline, seconds.isFinite, seconds > 0 else { return false }
        let current = now()
        guard deadline > current else { checkExpiration(); return false }
        let newDeadline = min(deadline + seconds, current + Double(KeepAwakeDuration.entryMaximum * 60))
        guard newDeadline > deadline else { return false }
        self.deadline = newDeadline
        duration = .minutes(Int(ceil((newDeadline - current) / 60)))
        scheduleTimer()
        onChange?()
        return true
    }

    /// Switches the assertion kind for a running session without changing its deadline.
    @discardableResult
    func updateDisplayPreference(keepDisplayAwake: Bool) -> Bool {
        guard isActive else { return true }
        return assertion.acquire(keepDisplayAwake: keepDisplayAwake)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let wasActive = isActive
        isActive = false
        duration = nil
        deadline = nil
        assertion.release()
        if wasActive { onChange?() }
    }

    /// Ends an expired session (called by the timer and after wake).
    func checkExpiration() {
        guard isActive, let remaining else { return }
        if remaining <= 0 {
            stop()
            onExpired?()
        } else {
            scheduleTimer()
        }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard let remaining else { return }
        let timer = Timer(timeInterval: remaining + 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkExpiration() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
