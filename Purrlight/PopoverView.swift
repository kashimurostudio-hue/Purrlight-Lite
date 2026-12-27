import SwiftUI

/// Compact controls shown when the cat is clicked. Every area has a fixed
/// height so state changes never resize (and therefore never move) the popover.
struct PopoverView: View {
    static let size = NSSize(width: 310, height: 340)

    let model: AppModel
    let openSettings: () -> Void
    let quit: () -> Void
    var openShelf: () -> Void = {}

    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.english.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isEditingDuration = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(nsImage: CatIcon.image(plump: model.keepAwake.isActive))
                    .renderingMode(.template).foregroundStyle(palette.accent)
                Text(verbatim: "Purrlight").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                footer
            }.frame(height: 24)
            screenSection.dashboardCard()
            keepAwakeSection.dashboardCard()

            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button(action: openShelf) {
                    Label("File Shelf", systemImage: "tray.2").frame(maxWidth: .infinity)
                }

            }
        }
        .id(language)
        .environment(\.locale, (AppLanguage(rawValue: language) ?? .english).locale)
        .padding(12)
        .foregroundStyle(.white)
        .buttonStyle(PurrButtonStyle())
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background { palette.background }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: model.keepAwake.isActive)
        .onAppear { model.refreshBrightnessPermission() }
    }

    // MARK: Brightness

    private var screenSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Brightness") {
                if model.brightnessNeedsPermission {
                    Button(action: BrightnessKeyController.openPermissionSettings) {
                        Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                    }.buttonStyle(.plain).help(Text("Allow Accessibility access…"))
                    .accessibilityLabel(Text("Allow Accessibility access…"))
                }
            }
            HStack(spacing: 7) {
                brightnessButton(title: "Minimum", systemImage: "sun.min", low: true)
                brightnessButton(title: "Maximum", systemImage: "sun.max.fill", low: false)
            }
        }
    }

    private func brightnessButton(title: LocalizedStringKey, systemImage: String, low: Bool) -> some View {
        let action: ShortcutAction = low ? .brightnessLow : .brightnessHigh
        return Button {
            model.setBrightness(low: low)
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity)
        }
        .help(Text(model.shortcuts.shortcut(for: action)?.displayString ?? ""))
    }

    // MARK: Keep Awake

    private var keepAwakeSection: some View {
        let isUnlimited = model.selectedDuration == .untilStopped
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Keep Awake") {
                countdown
            }

            HStack(spacing: 5) {
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button { model.selectedDuration = .minutes(minutes) } label: {
                        Text(verbatim: minutes == 60 ? L10n.text("1h") : L10n.format("%dm", minutes)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PurrButtonStyle(emphasized: model.selectedDuration == .minutes(minutes)))
                    .accessibilityLabel(Text("Select \(minutes) minutes"))
                    .accessibilityAddTraits(model.selectedDuration == .minutes(minutes) ? [.isSelected] : [])
                }
            }
            .frame(height: 24)

            DurationTrack(minutes: selectedMinutesBinding, isEnabled: !isUnlimited)

            HStack(spacing: 8) {
                durationLabel
                Spacer(minLength: 0)
                Toggle(isOn: Binding(get: { isUnlimited }, set: { setUnlimited($0) })) {
                    Image(systemName: "infinity")
                }
                .toggleStyle(PurrToggleStyle())
                .controlSize(.small)
                .help(Text("Until stopped"))
                .accessibilityLabel(Text("Until stopped"))
            }
            .frame(height: 24)

            actionButtons
                .frame(height: 24)

            if model.keepAwakeFailed || model.automationMessage != nil {
                (model.keepAwakeFailed ? Text("Couldn’t start Keep Awake. Please try again.") : Text(verbatim: model.automationMessage ?? " "))
                .font(.caption)
                .foregroundStyle(.red)
                .frame(height: 14)
                .lineLimit(1)
                .help(model.automationMessage ?? "")
                .accessibilityHidden(!model.keepAwakeFailed && model.automationMessage == nil)
            }
        }
    }

    /// Fixed-width status: Off / remaining time / ∞.
    private var countdown: some View {
        let keepAwake = model.keepAwake
        return Group {
            if keepAwake.isActive {
                if keepAwake.deadline != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        StatusBadge(isActive: true, text: Text(verbatim: Self.format(keepAwake.remaining ?? 0)))
                            .accessibilityLabel(Text("Time left: \(Self.format(keepAwake.remaining ?? 0))"))
                    }
                } else {
                    StatusBadge(isActive: true, text: Text(verbatim: "∞"))
                        .accessibilityLabel(Text("Until stopped"))
                }
            } else {
                StatusBadge(isActive: false, text: Text("Off"))
            }
        }
        .frame(width: 90, alignment: .trailing)
    }

    private var durationLabel: some View {
        Group {
            if isEditingDuration {
                DurationFields(minutes: selectedMinutesBinding) { isEditingDuration = false }
                    .onExitCommand { isEditingDuration = false }
            } else {
                Button {
                    isEditingDuration = true
                } label: {
                    Text(model.selectedDuration.title)
                        .font(.body.monospacedDigit())
                        .lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(Text("Click to enter an exact duration"))
                .accessibilityHint(Text("Click to enter an exact duration"))
            }
        }
        .frame(width: 190, alignment: .leading)
    }

    @ViewBuilder private var actionButtons: some View {
        if model.keepAwake.isActive {
            HStack(spacing: 5) {
                if model.hasPendingDurationChange {
                    Button("Apply") { model.startKeepAwake() }
                        .help(Text("Starts the selected duration from now"))
                }
                if model.keepAwake.deadline != nil {
                    Button { model.extendKeepAwake() } label: {
                        Text("+15 min").frame(maxWidth: .infinity)
                    }.help(Text("Add 15 minutes to the remaining time"))
                }
                Button { model.stopKeepAwake() } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }.buttonStyle(PurrButtonStyle(emphasized: true))
            }
        } else {
            Button {
                model.startKeepAwake()
            } label: {
                Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PurrButtonStyle(emphasized: true))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Button(action: openSettings) {
                Image(systemName: "gearshape").frame(width: 26, height: 24)
            }.help(Text("Settings…")).accessibilityLabel(Text("Settings…"))
            Button(action: quit) {
                Image(systemName: "power").frame(width: 26, height: 24)
            }.help(Text("Quit")).accessibilityLabel(Text("Quit"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.85))
    }

    // MARK: Helpers

    /// Minutes shown by the track; keeps the last chosen minutes while ∞ is on.
    private var selectedMinutesBinding: Binding<Int> {
        Binding(
            get: {
                if case .minutes(let value) = model.selectedDuration { return value }
                return model.lastFiniteMinutes
            },
            set: { model.selectedDuration = .minutes($0) })
    }

    private func setUnlimited(_ unlimited: Bool) {
        model.selectedDuration = unlimited ? .untilStopped : .minutes(model.lastFiniteMinutes)
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded(.up))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

private struct SectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            trailing()
        }
        .frame(height: 18)
    }
}

/// Small dot + text status, monospaced so changing digits don't shift it.
private struct StatusBadge: View {
    let isActive: Bool
    let text: Text

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isActive ? Color.primary.opacity(0.8) : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
            text
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(isActive ? 1 : 0.75))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Explicit white labels avoid macOS accent tint washing out small controls.
private struct PurrButtonStyle: ButtonStyle {
    var emphasized = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.controlSize) private var controlSize
    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    func makeBody(configuration: Configuration) -> some View {
        let mini = controlSize == .mini
        let shape = RoundedRectangle(cornerRadius: mini ? 6 : 8, style: .continuous)
        return configuration.label
            .font(.system(size: mini ? 10 : 12, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.83)
            .foregroundStyle(emphasized ? Color.black.opacity(0.84) : .white)
            .padding(.horizontal, mini ? 4 : 8)
            .frame(height: mini ? 18 : 25)
            .background(emphasized ? palette.accent : Color.white.opacity(0.085), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.68 : 0.11)))
            .contentShape(shape)
            .opacity(!isEnabled ? 0.48 : configuration.isPressed ? 0.70 : 1)
    }
}

private extension View {
    func dashboardCard() -> some View {
        padding(.horizontal, 11).padding(.vertical, 10)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(.white.opacity(0.085)).allowsHitTesting(false))
    }
}

private struct PurrToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label

        }
        .buttonStyle(PurrButtonStyle(emphasized: configuration.isOn))
        .accessibilityValue(Text(configuration.isOn ? LocalizedStringKey("On") : LocalizedStringKey("Off")))
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
    }
}
