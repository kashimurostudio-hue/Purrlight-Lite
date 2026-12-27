import AppKit
import ServiceManagement
import UserNotifications
import Observation
import IOKit.ps

struct PowerState: Equatable {
    let onBattery: Bool
    let percentage: Int?

    static func read() -> PowerState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return nil }
        let battery = type as String == kIOPSBatteryPowerValue
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return PowerState(onBattery: battery, percentage: min(100, max(0, current * 100 / maximum)))
        }
        return PowerState(onBattery: battery, percentage: nil)
    }
}

@MainActor
final class PowerMonitor {
    var onChange: ((PowerState) -> Void)?
    private var source: CFRunLoopSource?
    func start() {
        guard source == nil else { return }
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
                if let state = PowerState.read() { monitor.onChange?(state) }
            }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }
    func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
    }
    deinit { if let source { CFRunLoopSourceInvalidate(source) } }
}

@MainActor
@Observable
final class SystemServices {
    static let shared = SystemServices()
    private(set) var loginEnabled = false
    private(set) var loginNeedsApproval = false
    private(set) var loginBusy = false
    private(set) var notificationAllowed = false
    private(set) var notificationBusy = false
    private(set) var testNotificationBusy = false
    private(set) var bannersEnabled = false
    private(set) var notificationStatusKey = "Checking notification permission…"
    var notificationStatus: String { L10n.text(notificationStatusKey) }
    private(set) var messageKey: String?
    var message: String? { messageKey.map { L10n.text($0) } }

    func refresh() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
        loginNeedsApproval = status == .requiresApproval
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            updateNotificationState(settings)
        }
    }

    private func updateNotificationState(_ settings: UNNotificationSettings) {
        notificationAllowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        bannersEnabled = settings.alertSetting == .enabled && settings.alertStyle != .none
        if !notificationAllowed {
            notificationStatusKey = "Notifications are not allowed in macOS."
        } else if !bannersEnabled || settings.authorizationStatus == .provisional {
            notificationStatusKey = "Allowed, but banners are off. Check Notification Center."
        } else {
            notificationStatusKey = "Notifications and banners are allowed."
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func sendTestNotification() {
        guard !testNotificationBusy else { return }
        testNotificationBusy = true
        Task {
            defer { testNotificationBusy = false }
            await sendNotification(test: true)
        }
    }

    func setLoginEnabled(_ enabled: Bool) {
        guard !loginBusy else { return }
        loginBusy = true
        Task {
            defer { loginBusy = false; refresh() }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                messageKey = nil
            } catch { messageKey = "Could not update login settings. Please try again in System Settings." }
        }
    }

    func requestNotifications(completion: @escaping (Bool) -> Void) {
        guard !notificationBusy else { return }
        notificationBusy = true
        Task {
            defer { notificationBusy = false }
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                notificationAllowed = granted
                updateNotificationState(await UNUserNotificationCenter.current().notificationSettings())
                messageKey = granted ? nil : "Notifications are disabled. You can allow Purrlight in System Settings → Notifications."
                completion(granted)
            } catch {
                messageKey = "Could not enable notifications. Please check System Settings."
                completion(false)
            }
        }
    }

    func notifyTimerFinished() {
        Task { await sendNotification(test: false) }
    }

    private func sendNotification(test: Bool) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        updateNotificationState(settings)
        guard notificationAllowed else {
            messageKey = "Notifications are disabled. You can allow Purrlight in System Settings → Notifications."
            return
        }
        let content = UNMutableNotificationContent()
        content.title = L10n.text(test ? "Purrlight notification test" : "Time for a catnap")
        content.body = L10n.text(test ? "Notifications are working. This is a test; your timer has not changed." : "Your Keep Awake timer has finished. Your Mac can sleep normally again.")
        content.sound = .default
        let trigger: UNNotificationTrigger? = test ? UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false) : nil
        do {
            try await center.add(UNNotificationRequest(identifier: test ? "purrlight-notification-test" : UUID().uuidString, content: content, trigger: trigger))
            messageKey = test ? "Test scheduled in 3 seconds. If no banner appears, check Focus and Notification Center." : nil
        } catch {
            messageKey = "Could not deliver the timer notification."
        }
    }
}
