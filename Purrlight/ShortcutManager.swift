import Foundation
import Observation

/// Stores shortcut assignments, registers them as global hotkeys, and keeps the
/// previous working configuration if a change can't be registered.
@MainActor
@Observable
final class ShortcutManager {
    enum AssignmentResult: Equatable {
        case success
        case invalid
        case duplicate(ShortcutAction)
        case registrationFailed
    }

    private(set) var assignments: [ShortcutAction: Shortcut] = [:]
    /// Actions whose stored shortcut couldn't be registered (e.g. used by another app).
    private(set) var unavailableActions: Set<ShortcutAction> = []

    @ObservationIgnored var onAction: ((ShortcutAction) -> Void)?
    @ObservationIgnored private let registrar: HotKeyRegistering
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isSuspended = false
    private static let storageKey = "shortcuts"

    init(registrar: HotKeyRegistering, defaults: UserDefaults = .standard) {
        self.registrar = registrar
        self.defaults = defaults
        assignments = Self.load(from: defaults)
        registrar.onPress = { [weak self] id in
            MainActor.assumeIsolated {
                guard let self, !self.isSuspended,
                      let action = ShortcutAction.allCases.first(where: { $0.hotKeyID == id }) else { return }
                self.onAction?(action)
            }
        }
    }

    func registerAll() {
        unavailableActions = []
        for (action, shortcut) in assignments where !register(shortcut, for: action) {
            unavailableActions.insert(action)
        }
    }

    func shortcut(for action: ShortcutAction) -> Shortcut? { assignments[action] }

    /// True when the action has a shortcut that is currently registered.
    func isWorking(_ action: ShortcutAction) -> Bool {
        !isSuspended && assignments[action] != nil && !unavailableActions.contains(action)
    }

    /// Assigns (or clears, with `nil`) a shortcut. On failure the previous
    /// assignment stays registered and stored.
    @discardableResult
    func assign(_ shortcut: Shortcut?, to action: ShortcutAction) -> AssignmentResult {
        let previous = assignments[action]
        guard let shortcut else {
            registrar.unregister(id: action.hotKeyID)
            assignments[action] = nil
            unavailableActions.remove(action)
            save()
            return .success
        }
        guard shortcut.isValidGlobalShortcut else { return .invalid }
        if let other = assignments.first(where: { $0.key != action && $0.value == shortcut })?.key {
            return .duplicate(other)
        }
        if shortcut == previous && !unavailableActions.contains(action) { return .success }

        registrar.unregister(id: action.hotKeyID)
        if register(shortcut, for: action) {
            assignments[action] = shortcut
            unavailableActions.remove(action)
            save()
            return .success
        }
        // Restore the previous working hotkey.
        if let previous, !unavailableActions.contains(action) {
            if !register(previous, for: action) { unavailableActions.insert(action) }
        }
        return .registrationFailed
    }

    /// Temporarily ignores hotkeys, e.g. while recording a new shortcut.
    func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended else { return }
        isSuspended = suspended
        if suspended {
            for action in assignments.keys { registrar.unregister(id: action.hotKeyID) }
        } else {
            registerAll()
        }
    }

    // MARK: - Private

    private func register(_ shortcut: Shortcut, for action: ShortcutAction) -> Bool {
        registrar.register(keyCode: shortcut.keyCode, carbonModifiers: shortcut.carbonModifiers,
                           id: action.hotKeyID)
    }

    private func save() {
        // Every known action is stored; cleared ones as null, so they stay cleared.
        var stored: [String: Shortcut?] = [:]
        for action in ShortcutAction.allCases { stored[action.rawValue] = .some(assignments[action]) }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private static func load(from defaults: UserDefaults) -> [ShortcutAction: Shortcut] {
        let stored = defaults.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode([String: Shortcut?].self, from: $0) } ?? [:]
        var result: [ShortcutAction: Shortcut] = [:]
        for action in ShortcutAction.allCases {
            if let entry = stored[action.rawValue] {
                result[action] = entry                 // configured (possibly cleared)
            }
        }
        // Defaults only for actions never configured, and never if they would duplicate.
        for action in ShortcutAction.allCases where stored[action.rawValue] == nil {
            if let shortcut = action.defaultShortcut, !result.values.contains(shortcut) {
                result[action] = shortcut
            }
        }
        return result
    }
}
