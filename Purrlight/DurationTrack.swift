import SwiftUI

/// "Stretch the cat" duration control: a horizontal track with a draggable cat.
/// Uses a logarithmic mapping (1 min … 12 h) and one-minute precision.
/// Dragging only changes the selection; it never starts a session.
struct DurationTrack: View {
    @Binding var minutes: Int
    var isEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isDragging = false
    /// Visual rubber-band offset when dragging past either end (never changes the value).
    @State private var overshoot: CGFloat = 0

    private let thumbSize: CGFloat = 24
    private let trackHeight: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let usable = max(1, geometry.size.width - thumbSize)
            let position = KeepAwakeDuration.trackPosition(forMinutes: minutes)
            let thumbX = CGFloat(position) * usable + overshoot

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.25))
                    .frame(height: trackHeight)
                    .padding(.horizontal, thumbSize / 2)
                Capsule()
                    .fill(Color.primary.opacity(0.65))
                    .frame(width: max(0, thumbX + thumbSize / 2 - thumbSize / 2), height: trackHeight)
                    .padding(.leading, thumbSize / 2)
                    // Subtle elastic feel: the filled part thins slightly while stretched.
                    .scaleEffect(y: isDragging ? 0.8 : 1, anchor: .center)
                thumb
                    .offset(x: thumbX)
            }
            .frame(height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(dragGesture(usable: usable))
        }
        .frame(height: thumbSize + 4)
        .opacity(isEnabled ? 1 : 0.4)
        .allowsHitTesting(isEnabled)
        .focusable(isEnabled)
        .focused($isFocused)
        .onKeyPress(.leftArrow) { adjust(by: -1); return .handled }
        .onKeyPress(.rightArrow) { adjust(by: 1); return .handled }
        .accessibilityElement()
        .accessibilityLabel(Text("Keep Awake duration"))
        .accessibilityValue(Text(KeepAwakeDuration.format(minutes: minutes)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(by: 1)
            case .decrement: adjust(by: -1)
            @unknown default: break
            }
        }
    }

    private var thumb: some View {
        ZStack {
            Circle()
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: isDragging ? 2 : 1, y: 0.5)
            Circle()
                .strokeBorder(isFocused ? Color.primary : Color.secondary.opacity(0.4),
                              lineWidth: isFocused ? 2 : 0.5)
            Image(nsImage: CatIcon.image(plump: false))
                .renderingMode(.template)
                .foregroundStyle(.primary)
                .frame(width: 18, height: 18)
        }
        .frame(width: thumbSize, height: thumbSize)
        .scaleEffect(isDragging && !reduceMotion ? 1.12 : 1)
    }

    private func dragGesture(usable: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                isDragging = true
                isFocused = true
                let raw = value.location.x - thumbSize / 2
                let clamped = min(max(raw, 0), usable)
                minutes = KeepAwakeDuration.minutes(atTrackPosition: Double(clamped / usable))
                // Rubber band beyond the ends, capped to a few points.
                let excess = raw - clamped
                overshoot = reduceMotion ? 0 : max(-6, min(6, excess * 0.25))
            }
            .onEnded { _ in
                let animation: Animation? = reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6)
                withAnimation(animation) {
                    isDragging = false
                    overshoot = 0
                }
            }
    }

    private func adjust(by direction: Int) {
        let current = min(max(minutes, KeepAwakeDuration.trackRange.lowerBound),
                          KeepAwakeDuration.trackRange.upperBound)
        let step = KeepAwakeDuration.step(forMinutes: direction > 0 ? current : max(1, current - 1))
        let next = current + direction * step
        minutes = min(max(next, KeepAwakeDuration.trackRange.lowerBound), KeepAwakeDuration.trackRange.upperBound)
    }
}

/// Exact entry of hours and minutes (allows durations beyond the track's range).
struct DurationFields: View {
    @Binding var minutes: Int
    var autoFocus = true
    var showsCommitButton = true
    var onCommit: () -> Void = {}

    @State private var hoursText = ""
    @State private var minutesText = ""
    @FocusState private var focusedField: Field?
    private enum Field { case hours, minutes }

    var body: some View {
        HStack(spacing: 4) {
            TextField(String(), text: $hoursText)
                .frame(width: 34)
                .focused($focusedField, equals: .hours)
                .accessibilityLabel(Text("Hours"))
            Text("h")
            TextField(String(), text: $minutesText)
                .frame(width: 34)
                .focused($focusedField, equals: .minutes)
                .accessibilityLabel(Text("Minutes"))
            Text("min")
            if showsCommitButton {
                Button {
                    commit()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Set Duration"))
            }
        }
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        .onSubmit(commit)
        .onAppear {
            hoursText = String(minutes / 60)
            minutesText = String(minutes % 60)
            if autoFocus { focusedField = .hours }
        }
        .onChange(of: focusedField) { old, new in
            if old != nil && new == nil { commit() }   // commit when leaving the fields
        }
    }

    private func commit() {
        let hours = min(99, max(0, Int(hoursText.trimmingCharacters(in: .whitespaces)) ?? 0))
        let mins = min(KeepAwakeDuration.entryMaximum, max(0, Int(minutesText.trimmingCharacters(in: .whitespaces)) ?? 0))
        let total = min(max(hours * 60 + mins, 1), KeepAwakeDuration.entryMaximum)
        minutes = total
        hoursText = String(total / 60)
        minutesText = String(total % 60)
        onCommit()
    }
}
