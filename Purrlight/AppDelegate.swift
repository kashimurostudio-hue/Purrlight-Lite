import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var model: AppModel?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var shelfWindow: NSPanel?
    private var quickStartWindow: NSWindow?
    private var statusTimer: Timer?
    private var iconState: (awake: Bool, colored: Bool)?
    private let shelf = FileShelf()
    private var languageObserver: NSObjectProtocol?
    private static let hasLaunchedKey = "hasLaunchedBefore"

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }
        #if DEBUG
        if CommandLine.arguments.contains("--import-preferences") {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            let keys: Set<String> = ["interfaceLanguage", "shortcuts", "lowBrightnessSteps", "highBrightnessSteps",
                "defaultKeepAwakeDuration", "lastDefaultKeepAwakeMinutes", "keepDisplayAwake", "quickToggleOnClick",
                "activateAtLaunch", "activateOnPower", "stopOnUnplug", "stopOnLowBattery", "batteryThreshold",
                "notifyWhenFinished", "coloredCat", "hasLaunchedBefore"]
            if let values = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                for (key, value) in values where keys.contains(key) { UserDefaults.standard.set(value, forKey: key) }
                UserDefaults.standard.synchronize()
                print("Imported Purrlight preferences")
            }
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--export-preferences") {
            let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
            if let data = try? PropertyListSerialization.data(fromPropertyList: domain, format: .xml, options: 0) {
                FileHandle.standardOutput.write(data)
            }
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--notification-status") {
            Task { @MainActor in
                let center = UNUserNotificationCenter.current()
                let settings = await center.notificationSettings()
                print("NOTIFICATIONS authorization=\(settings.authorizationStatus.rawValue) alert=\(settings.alertSetting.rawValue) style=\(settings.alertStyle.rawValue) sound=\(settings.soundSetting.rawValue) center=\(settings.notificationCenterSetting.rawValue) preference=\(UserDefaults.standard.bool(forKey: "notifyWhenFinished"))")
                let delivered = await center.deliveredNotifications()
                print("DELIVERED count=\(delivered.count)")
                for notification in delivered {
                    print("DELIVERED date=\(notification.date) title=\(notification.request.content.title)")
                }
                fflush(stdout)
                NSApp.terminate(nil)
            }
            return
        }
        if CommandLine.arguments.contains("--verify-power") {
            print("POWER", PowerState.read() as Any)
            fflush(stdout)
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--brightness-key-test") { runBrightnessKeyTest(); return }
        if CommandLine.arguments.contains("--verify-keep-awake") { runKeepAwakeScenario(); return }
        #endif

        configureMainMenu()
        UNUserNotificationCenter.current().delegate = self
        let model = AppModel()
        model.onTimerFinished = { SystemServices.shared.notifyTimerFinished() }
        model.onOpenFileShelf = { [weak self] in self?.showShelf() }
        model.start()
        model.onStatusChange = { [weak self] in self?.statusChanged() }
        self.model = model
        shelf.onItemsChange = { [weak self] in self?.updateStatusIcon() }

        languageObserver = NotificationCenter.default.addObserver(forName: AppLanguage.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsWindow?.title = L10n.text("Purrlight Settings")
                self?.quickStartWindow?.title = L10n.text("Quick Start")
                self?.shelfWindow?.title = L10n.text("File Shelf")
                self?.configureMainMenu()
                self?.updateStatusIcon()
            }
        }

        let item = NSStatusBar.system.statusItem(withLength: 24)
        item.autosaveName = "BarPilotControl" // Legacy preference key: retain existing menu placement.
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        updateStatusIcon()

        popover.appearance = NSAppearance(named: .darkAqua)
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if !UserDefaults.standard.bool(forKey: Self.hasLaunchedKey) {
            UserDefaults.standard.set(true, forKey: Self.hasLaunchedKey)
            showQuickStart()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
        statusTimer?.invalidate()
        shelf.shutdown()
        model?.shutdown()
        #if DEBUG
        scenarioModel?.shutdown()
        #endif
    }

    /// Standard responder-chain commands also work in this menu-bar-only app.
    private func configureMainMenu() {
        let main = NSMenu()
        let application = NSMenuItem()
        let appMenu = NSMenu(title: "Purrlight")
        let settings = NSMenuItem(title: L10n.text("Settings…"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        let guide = NSMenuItem(title: L10n.text("Quick Start"), action: #selector(showQuickStart), keyEquivalent: "")
        guide.target = self
        appMenu.addItem(guide)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L10n.text("Quit Purrlight"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        application.submenu = appMenu
        main.addItem(application)
        let edit = NSMenuItem()
        let editMenu = NSMenu(title: L10n.text("Edit"))
        editMenu.addItem(NSMenuItem(title: L10n.text("Undo Last Move"), action: NSSelectorFromString("undoShelfMove:"), keyEquivalent: "z"))
        editMenu.addItem(.separator())
        for (title, selector, key) in [("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            editMenu.addItem(NSMenuItem(title: L10n.text(title), action: NSSelectorFromString(selector), keyEquivalent: key))
        }
        edit.submenu = editMenu
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    // MARK: - Status item

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp || (event?.modifierFlags.contains(.control) ?? false)
        if model?.quickToggleOnClick == true {
            if isRightClick {
                togglePopover()
            } else {
                popover.performClose(nil)
                model?.perform(.toggleKeepAwake)
            }
        } else if isRightClick {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    static func nextLabelUpdate(_ remaining: TimeInterval) -> TimeInterval? {
        guard remaining > 60 else { return nil }
        return remaining - (ceil(remaining / 60) - 1) * 60 + 0.05
    }

    private func statusChanged() {
        updateStatusIcon()
    }

    /// The cat looks plumper while Keep Awake is on; the label describes the state.
    private func updateStatusIcon() {
        guard let button = statusItem?.button, let model else { return }
        statusTimer?.invalidate()
        statusTimer = nil
        // The label only changes at minute boundaries. Expiration has its own timer.
        let previewInterval: TimeInterval? = nil
        if let delay = previewInterval ?? model.keepAwake.remaining.flatMap(Self.nextLabelUpdate) {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateStatusIcon() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            statusTimer = timer
        }
        let keepAwake = model.keepAwake.isActive
        var parts = ["Purrlight"]
        if keepAwake {
            if let seconds = model.keepAwake.remaining {
                parts.append(L10n.format("Awake for %d more min", max(1, Int(ceil(seconds / 60)))))
            } else { parts.append(L10n.text("Awake until stopped")) }
            parts.append(L10n.text(model.keepDisplayAwake ? "Screen stays on" : "Screen may sleep"))
        } else { parts.append(L10n.text("Keep Awake off")) }
        parts.append(L10n.format("Files on shelf: %d", shelf.items.count))
        let label = parts.joined(separator: ", ")
        let colored = model.coloredCat && keepAwake
        if iconState?.awake != keepAwake || iconState?.colored != colored {
            button.image = CatIcon.image(plump: keepAwake, colored: colored)
            iconState = (keepAwake, colored)
        }
        button.image?.accessibilityDescription = label
        button.setAccessibilityLabel(label)
        button.toolTip = label + (model.quickToggleOnClick ? L10n.text(" — Click to start or stop; right-click for controls") : L10n.text(" — Click for controls"))
    }

    private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model?.refreshBrightnessPermission()
            guard let model else { return }
            if popover.contentViewController == nil {
                let host = NSHostingController(rootView: PopoverView(
                    model: model,
                    openSettings: { [weak self] in self?.showSettings() },
                    quit: { NSApp.terminate(nil) },
                    openShelf: { [weak self] in self?.showShelf() }))
                host.sizingOptions = []                 // never resize the popover from content changes
                popover.contentViewController = host
                popover.contentSize = PopoverView.size
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu() {
        popover.performClose(nil)
        let menu = NSMenu()
        let settings = NSMenuItem(title: L10n.text("Settings…"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        let shelfItem = NSMenuItem(title: L10n.text("File Shelf"), action: #selector(showShelf), keyEquivalent: "")
        shelfItem.target = self
        menu.addItem(shelfItem)
        menu.addItem(.separator())
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L10n.text("Quit Purrlight"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func openSettingsFromMenu() { showSettings() }

    @objc private func showShelf() {
        popover.performClose(nil)
        if shelfWindow == nil {
            let panel = FileShelfPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 520),
                                styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = L10n.text("File Shelf")
            panel.contentViewController = NSHostingController(rootView: FileShelfView(shelf: shelf, addFiles: { [weak self] in
                guard let self else { return }
                self.shelf.chooseFiles(for: self.shelfWindow)
            }, moveFiles: { [weak self] in
                guard let self else { return }
                self.shelf.chooseMoveDestination(for: self.shelfWindow)
            }))
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.contentMinSize = NSSize(width: 500, height: 520)
            panel.setFrameAutosaveName("PurrlightFileShelfMove")
            panel.setContentSize(NSSize(width: 500, height: 520))
            panel.center()
            shelfWindow = panel
        }
        NSApp.activate()
        shelfWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showQuickStart() {
        popover.performClose(nil)
        if quickStartWindow?.isVisible != true {
            let controller = NSHostingController(rootView: QuickStartView { [weak self] in self?.quickStartWindow?.close() })
            let window = NSWindow(contentViewController: controller)
            window.title = L10n.text("Quick Start")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            quickStartWindow = window
        }
        NSApp.activate()
        quickStartWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Settings window

    private func showSettings() {
        guard let model else { return }
        popover.performClose(nil)
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(model: model, openShelf: { [weak self] in self?.showShelf() }, openQuickStart: { [weak self] in self?.showQuickStart() }))
            let window = NSWindow(contentViewController: controller)
            window.title = L10n.text("Purrlight Settings")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    /// Development-only runtime scenario for checking power assertions with pmset.
    /// Uses separate preferences so the user's settings are untouched.
    private var scenarioModel: AppModel?
    private func runKeepAwakeScenario() {
        let defaults = UserDefaults(suiteName: "PurrlightVerification")!
        defaults.removePersistentDomain(forName: "PurrlightVerification")
        let model = AppModel(shortcuts: ShortcutManager(registrar: CarbonHotKeyRegistrar(), defaults: defaults),
                             defaults: defaults)
        scenarioModel = model
        func step(_ t: Double, _ label: String, _ action: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                action()
                print("STEP t=\(Int(t)) \(label) active=\(model.keepAwake.isActive) remaining=\(Int(model.keepAwake.remaining ?? -1)) failed=\(model.keepAwakeFailed)")
                fflush(stdout)
            }
        }
        if CommandLine.arguments.contains("--quick-quit") {
            step(1, "startUnlimited") { model.startKeepAwake(.untilStopped) }
            step(6, "quit") { NSApp.terminate(nil) }
            return
        }
        step(1, "start30-system(shortcut)") { model.selectedDuration = .minutes(30); model.perform(.toggleKeepAwake) }
        step(4, "restart45") { model.startKeepAwake(.minutes(45)) }
        step(7, "displayOn") { model.keepDisplayAwake = true }
        step(10, "stop(shortcut)") { model.perform(.toggleKeepAwake) }
        step(13, "start1min-system") { model.keepDisplayAwake = false; model.startKeepAwake(.minutes(1)) }
        step(76, "afterExpiry") {}
        step(78, "startUnlimited") { model.startKeepAwake(.untilStopped) }
        step(81, "quit") { NSApp.terminate(nil) }
    }

    /// Experiment (Debug only): post ONE synthetic brightness-up key press.
    /// NX_KEYTYPE_BRIGHTNESS_UP = 2 (IOKit ev_keymap.h); system-defined event subtype 8.
    private func runBrightnessKeyTest() {
        let hadAccess = CGPreflightPostEventAccess()
        print("BRIGHTNESS preflightPostEventAccess=\(hadAccess)")
        guard hadAccess else {
            let granted = CGRequestPostEventAccess()
            print("BRIGHTNESS requestPostEventAccess=\(granted) (grant in System Settings, then rerun)")
            fflush(stdout)
            NSApp.terminate(nil)
            return
        }
        let keyType = 2 // NX_KEYTYPE_BRIGHTNESS_UP
        for (label, state) in [("down", 0xA), ("up", 0xB)] {
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                           context: nil, subtype: 8, data1: (keyType << 16) | (state << 8),
                                           data2: -1)
            let cgEvent = event?.cgEvent
            cgEvent?.post(tap: .cghidEventTap)
            print("BRIGHTNESS posted key-\(label) eventCreated=\(cgEvent != nil)")
        }
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
    }

    #endif
}
