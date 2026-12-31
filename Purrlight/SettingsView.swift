import SwiftUI
import ServiceManagement

struct SettingsView: View {
    let model: AppModel
    var openShelf: () -> Void = {}
    var openQuickStart: () -> Void = {}
    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.english.rawValue
    @State private var directBrightness = false
    @State private var hasPermission = false
    @State var selectedTab = 0
    private let services = SystemServices.shared

    private var tabTitles: [LocalizedStringKey] { ["Controls", "Automation", "Appearance", "About Purrlight"] }
    private var tabIcons: [String] { ["slider.horizontal.3", "bolt.fill", "paintpalette.fill", "info.circle.fill"] }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Purrlight").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(verbatim: "BASE").font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(palette.accent)
                }
            }.padding(.bottom, 20)
            ForEach(0..<4, id: \.self) { i in
                Button { selectedTab = i } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tabIcons[i]).frame(width: 17).foregroundStyle(palette.accent)
                        Text(tabTitles[i]).fontWeight(selectedTab == i ? .semibold : .regular)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                     .padding(10).background(palette.accent.opacity(selectedTab == i ? 0.17 : 0), in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).accessibilityAddTraits(selectedTab == i ? .isSelected : [])
            }
            Divider().padding(.vertical, 8)
            Button(action: openShelf) { Label("File Shelf", systemImage: "tray.2").padding(8) }.buttonStyle(.plain)

            Spacer()
            Button(action: openQuickStart) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(palette.accent)
                    Text("Quick Start").font(.headline)
                    Text("Explore in a minute").font(.caption).foregroundStyle(.secondary)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain)
            Picker("Interface Language", selection: $language) {
                ForEach(AppLanguage.allCases) { item in Text(verbatim: item.name).tag(item.rawValue) }
            }.labelsHidden().frame(maxWidth: .infinity).padding(.top, 6)
        }.padding(14).frame(width: 196).background(.black.opacity(0.2))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(tabTitles[selectedTab]).font(.system(size: 23, weight: .bold, design: .rounded))
                    .padding(.horizontal, 22).padding(.top, 20)
                preferences.id(selectedTab)
            }
        }
        .environment(\.locale, (AppLanguage(rawValue: language) ?? .english).locale)
        .onChange(of: language) { _, _ in
            NotificationCenter.default.post(name: AppLanguage.didChange, object: nil)
        }
        .tint(palette.accent)
        .background(palette.background)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .frame(width: 700, height: 600)
        .onAppear { directBrightness = model.brightness.directAvailable; hasPermission = model.brightness.hasPermission; services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            guard let window = event.object as? NSWindow, window.title == L10n.text("Purrlight Settings") else { return }
            directBrightness = model.brightness.directAvailable; hasPermission = model.brightness.hasPermission
            services.refresh()
        }
    }

    private var preferences: some View {
        Form {
            if selectedTab == 0 {
            Section("Brightness") {
                if directBrightness {
                    Label(language == "ru" ? "Встроенный экран · прямое управление" : "Built-in display · direct control",
                          systemImage: "sun.max.fill").foregroundStyle(palette.accent)
                } else {
                    LabeledContent("Accessibility") {
                        if hasPermission {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .labelStyle(.titleAndIcon)
                        } else {
                            Button("Open Settings…") { BrightnessKeyController.openPermissionSettings() }
                        }
                    }
                    if !hasPermission {
                        Text("If access is enabled but unavailable, remove the old Purrlight entry and add this copy again. Local builds may require permission again after an update.")
                            .settingsFootnote()
                        Button("Show this app in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                    }
                }
                Picker("Minimum level", selection: Binding(get: { model.lowBrightnessSteps }, set: { model.configureBrightness(low: $0) })) {
                    ForEach(0...model.highBrightnessSteps, id: \.self) { level in
                        Text(verbatim: "\(level) / 16").tag(level)
                    }
                }
                Picker("Maximum level", selection: Binding(get: { model.highBrightnessSteps }, set: { model.configureBrightness(high: $0) })) {
                    ForEach(model.lowBrightnessSteps...16, id: \.self) { level in
                        Text(verbatim: "\(level) / 16").tag(level)
                    }
                }
                if directBrightness {
                    Text(verbatim: language == "ru" ? "Уровень от 0 до 16. Изменения применяются при нажатии «Минимум» или «Максимум»." : "Levels range from 0 to 16. Press Minimum or Maximum to apply.").settingsFootnote()
                } else {
                    Text("Keyboard steps, not percentages. 0 is the darkest setting; 16 requests full brightness. Auto-brightness and your display may affect the result. Changes apply when you use Minimum or Maximum.").settingsFootnote()
                }
                if model.lowBrightnessSteps == 0 {
                    Text("At 0 the screen may be too dark to see. Use the Mac’s brightness-up key to restore it.").settingsFootnote()
                }
                ForEach(ShortcutAction.screenActions) { action in
                    ShortcutRow(action: action, manager: model.shortcuts)
                }
            }

            Section("File Shelf") {
                ShortcutRow(action: .openFileShelf, manager: model.shortcuts)
                Text("Opens the shelf above other windows without changing its contents.").settingsFootnote()
            }
            Section("Keep Awake") {
                LabeledContent("Default duration") {
                    HStack(spacing: 8) {
                        DurationFields(minutes: Binding(
                            get: { model.defaultDuration == .untilStopped ? model.lastDefaultMinutes : model.defaultDuration.rawValue },
                            set: { model.defaultDuration = .minutes($0) }),
                            autoFocus: false, showsCommitButton: false)
                            .disabled(isUnlimited)
                            .opacity(isUnlimited ? 0.4 : 1)
                        Toggle(isOn: Binding(
                            get: { isUnlimited },
                            set: { model.defaultDuration = $0 ? .untilStopped : .minutes(model.lastDefaultMinutes) })) {
                            Image(systemName: "infinity")
                                .frame(width: 18)
                        }
                        .toggleStyle(.button)
                        .tint(.gray)
                        .help(Text("Until stopped"))
                        .accessibilityLabel(Text("Until stopped"))
                    }
                }
                Toggle(isOn: Binding(get: { model.keepDisplayAwake }, set: { model.keepDisplayAwake = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep screen on")
                        Text("When off, the display may sleep while your Mac keeps working.")
                            .settingsFootnote()
                    }
                }
                ShortcutRow(action: .toggleKeepAwake, manager: model.shortcuts)
                Toggle(isOn: Binding(get: { model.quickToggleOnClick }, set: { model.quickToggleOnClick = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Click cat to start or stop")
                        Text("When enabled, right-click the cat to open controls.")
                            .settingsFootnote()
                    }
                }
            }
            } else if selectedTab == 1 {
                Section("Startup") {
                    Toggle("Launch at login", isOn: Binding(get: { services.loginEnabled }, set: { services.setLoginEnabled($0) }))
                        .disabled(services.loginBusy)
                    if services.loginNeedsApproval {
                        Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle("Start Keep Awake when Purrlight opens", isOn: Binding(get: { model.activateAtLaunch }, set: { model.activateAtLaunch = $0 }))
                    Text("Uses your default duration. Launch at login opens the app; this option also starts a session.").settingsFootnote()
                }
                Section("Power adapter") {
                    Toggle("Start when power is connected", isOn: Binding(get: { model.activateOnPower }, set: { model.activateOnPower = $0 }))
                    Toggle("Stop when power is disconnected", isOn: Binding(get: { model.stopOnUnplug }, set: { model.stopOnUnplug = $0 }))
                    Text("Connection rules apply when the power source changes. An active timer is never restarted.").settingsFootnote()
                }
                Section("Battery") {
                    if let power = model.powerState {
                        LabeledContent("Power source") {
                            Text(LocalizedStringKey(power.onBattery ? "Battery" : "Power adapter"))
                        }
                        if let percentage = power.percentage {
                            LabeledContent("Battery level", value: "\(percentage)%")
                        }
                    } else {
                        Text("Power information is currently unavailable.").settingsFootnote()
                    }
                    Toggle("Stop at low battery", isOn: Binding(get: { model.stopOnLowBattery }, set: { model.stopOnLowBattery = $0 }))
                    Picker("Battery limit", selection: Binding(get: { model.batteryThreshold }, set: { model.batteryThreshold = $0 })) {
                        Text("10%").tag(10); Text("20%").tag(20); Text("30%").tag(30)
                    }.disabled(!model.stopOnLowBattery)
                    Text("On battery power, stops the session at or below this level and prevents a new one until the battery recovers or power is connected.").settingsFootnote()
                }
                Section("Notifications") {
                    Toggle("Notify when the timer finishes", isOn: Binding(
                        get: { model.notifyWhenFinished },
                        set: { enabled in
                            if enabled { services.requestNotifications { model.notifyWhenFinished = $0 } }
                            else { model.notifyWhenFinished = false }
                        }))
                        .disabled(services.notificationBusy)
                    Text(services.notificationStatus).settingsFootnote()
                    HStack {
                        Button("Test notification") { services.sendTestNotification() }
                            .disabled(!services.notificationAllowed || services.testNotificationBusy)
                        Button("Notification settings…") { services.openNotificationSettings() }
                    }
                    Text("Alerts appear when a timed session ends naturally, not after Stop or during an unlimited session. Focus may silence banners.").settingsFootnote()
                    if model.notifyWhenFinished && !services.notificationAllowed {
                        Text("Allow Purrlight in System Settings → Notifications to receive alerts.").settingsFootnote()
                    }
                }
                if let message = services.message { Text(message).settingsFootnote() }
            } else if selectedTab == 2 {
                Section("Window theme") {
                    PalettePicker()
                    HStack(spacing: 12) {
                        Image(systemName: "moon.stars.fill").font(.title2).foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Keep Awake").font(.headline)
                            ProgressView(value: 0.64).tint(palette.accent)
                        }
                        Text(verbatim: "19:12").font(.headline.monospacedDigit())
                            .foregroundStyle(palette.accent)
                    }
                    .padding(16)
                    .background(palette.background, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(palette.accent.opacity(0.28)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(language == "ru" ? "Предпросмотр темы" : "Theme preview"))
                }
                Section("Menu bar") {
                    Toggle("Color the cat while Keep Awake is on", isOn: Binding(get: { model.coloredCat }, set: { model.coloredCat = $0 }))
                    HStack(spacing: 24) {
                        Label { Text("Resting") } icon: { Image(nsImage: CatIcon.image(plump: false)) }
                        Label { Text("Awake") } icon: { Image(nsImage: CatIcon.image(plump: true, colored: model.coloredCat)) }
                    }.padding(.vertical, 8)
                    Text("The cat also opens its eyes, so the active state is clear without relying on color.").settingsFootnote()
                }
            } else {
                Section("Purrlight") {
                    Text("Brightness, Keep Awake & File Shelf").settingsFootnote()
                    Text(verbatim: L10n.format("Version %@ · Build %@", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—", Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")).settingsFootnote()
                    Button("Quick Start", action: openQuickStart)
                    Link("kashimuro.com", destination: URL(string: "https://kashimuro.com/")!)
                    Link(language == "ru" ? "Новости в Telegram" : "Telegram channel", destination: URL(string: "https://t.me/kashimuro_studio")!)
                    Link("Support", destination: URL(string: "https://kashimuro.com/support/?product=purrlight")!)
                    Link("support@kashimuro.com", destination: URL(string: "mailto:support@kashimuro.com?subject=Purrlight%20support")!)
                    Link("Privacy Policy", destination: URL(string: "https://purrlight.pages.dev/\(language == "ru" ? "ru/" : "")privacy/")!)
                }
                Section("Closed lid") {
                    Text("Keep Awake prevents idle sleep. It does not override closing the lid. Use macOS closed-display mode with an external display and connected accessories.").settingsFootnote()
                    Link("Apple’s closed-display guide…", destination: URL(string: "https://support.apple.com/102282")!)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .id(language)
    }

    private var isUnlimited: Bool { model.defaultDuration == .untilStopped }
}

private extension View {
    func settingsFootnote() -> some View {
        font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One editable shortcut: recorder button, clear button, and an error line.
struct ShortcutRow: View {
    let action: ShortcutAction
    let manager: ShortcutManager
    @State private var isRecording = false
    @State private var message: String?
    @State private var monitor: Any?

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                Button(action: toggleRecording) {
                    Text(buttonTitle)
                        .monospacedDigit()
                        .frame(width: 104)
                }
                .accessibilityLabel(Text(action.title))
                .accessibilityValue(Text(buttonTitle))
                .accessibilityHint(Text("Press to record a new shortcut"))
                Button {
                    manager.assign(nil, to: action)
                    message = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(manager.shortcut(for: action) != nil && !isRecording ? 1 : 0)
                .disabled(manager.shortcut(for: action) == nil || isRecording)
                .accessibilityLabel(Text("Clear shortcut"))
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                if let error = currentError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var currentError: String? {
        if let message { return message }
        if manager.unavailableActions.contains(action) {
            return L10n.text("This shortcut is unavailable. It may be used by another app.")
        }
        return nil
    }

    private var buttonTitle: String {
        if isRecording { return L10n.text("Type shortcut…") }
        return manager.shortcut(for: action)?.displayString ?? L10n.text("Record Shortcut")
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        message = nil
        isRecording = true
        manager.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording { manager.setSuspended(false) }
        isRecording = false
    }

    private func handle(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Shortcut.relevantModifiers)
        if Int(event.keyCode) == 53 && modifiers.isEmpty { // Escape cancels
            stopRecording()
            return
        }
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        stopRecording()
        switch manager.assign(shortcut, to: action) {
        case .success:
            message = nil
        case .invalid:
            message = L10n.text("Use at least one of ⌘, ⌥ or ⌃.")
        case .duplicate(let other):
            message = L10n.format("Already used for “%@”.", other.title)
        case .registrationFailed:
            message = L10n.text("This shortcut is unavailable. It may be used by another app.")
        }
    }
}

enum WindowPalette: String, CaseIterable {
    case graphite, lagoon, dusk
    static let key = "windowPalette"
    var title: LocalizedStringKey {
        switch self {
        case .graphite: "Graphite"
        case .lagoon: "Lagoon"
        case .dusk: "Twilight"
        }
    }
    var accent: Color {
        switch self {
        case .graphite: Color(red: 0.72, green: 0.79, blue: 1.0)
        case .lagoon: Color(red: 0.46, green: 0.91, blue: 0.82)
        case .dusk: Color(red: 0.90, green: 0.72, blue: 1)
        }
    }
    var background: LinearGradient {
        let colors: [Color]
        switch self {
        case .graphite: colors = [Color(red: 0.14, green: 0.16, blue: 0.21), Color(red: 0.07, green: 0.08, blue: 0.11)]
        case .lagoon: colors = [Color(red: 0.05, green: 0.29, blue: 0.30), Color(red: 0.04, green: 0.11, blue: 0.19)]
        case .dusk: colors = [Color(red: 0.30, green: 0.17, blue: 0.38), Color(red: 0.10, green: 0.09, blue: 0.20)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct PalettePicker: View {
    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    var body: some View {
        HStack(spacing: 9) {
            ForEach(WindowPalette.allCases, id: \.self) { item in
                Button { palette = item } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item == palette ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.accent)
                        Text(item.title).font(.callout.weight(.medium))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(item.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(item.accent.opacity(item == palette ? 1 : 0.2), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == palette ? .isSelected : [])
            }
        }
    }
}
