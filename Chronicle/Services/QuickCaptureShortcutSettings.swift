//
//  QuickCaptureShortcutSettings.swift
//  Chronicle
//

import Combine
import Foundation

enum GlobalHotKeyRuntimeStatus: String, Equatable {
    case disabled
    case configured
    case registered
    case unavailable
}

final class QuickCaptureShortcutSettings: ObservableObject {
    static let shared = QuickCaptureShortcutSettings()

    @Published private(set) var isEnabled: Bool
    @Published private(set) var shortcut: GlobalHotKeyShortcut
    @Published private(set) var runtimeStatus: GlobalHotKeyRuntimeStatus

    private let defaults: UserDefaults
    private let hotKeyManager: HotKeyManager
    private var runtimeActive = false

    private convenience init() {
        self.init(
            defaults: AppRuntime.configuredDefaults(),
            hotKeyManager: .shared
        )
    }

    init(defaults: UserDefaults, hotKeyManager: HotKeyManager) {
        self.defaults = defaults
        self.hotKeyManager = hotKeyManager
        let initialEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        isEnabled = initialEnabled

        if let data = defaults.data(forKey: Keys.shortcut),
           let decoded = try? JSONDecoder().decode(GlobalHotKeyShortcut.self, from: data),
           decoded.isValid {
            shortcut = decoded
        } else {
            shortcut = .default
            Self.persist(.default, to: defaults)
        }
        runtimeStatus = initialEnabled ? .configured : .disabled
    }

    @discardableResult
    func activate() -> Result<Void, GlobalHotKeyRegistrationError> {
        runtimeActive = true
        guard isEnabled else {
            hotKeyManager.unregister()
            runtimeStatus = .disabled
            return .success(())
        }
        let result = hotKeyManager.register(shortcut)
        runtimeStatus = result.isSuccess ? .registered : .unavailable
        return result
    }

    func deactivate() {
        runtimeActive = false
        hotKeyManager.unregister()
        runtimeStatus = isEnabled ? .configured : .disabled
    }

    @discardableResult
    func setEnabled(_ requestedValue: Bool) -> Result<Void, GlobalHotKeyRegistrationError> {
        isEnabled = requestedValue
        defaults.set(requestedValue, forKey: Keys.enabled)
        guard requestedValue else {
            hotKeyManager.unregister()
            runtimeStatus = .disabled
            return .success(())
        }
        guard runtimeActive else {
            runtimeStatus = .configured
            return .success(())
        }
        let result = hotKeyManager.register(shortcut)
        runtimeStatus = result.isSuccess ? .registered : .unavailable
        return result
    }

    @discardableResult
    func setShortcut(
        _ requestedShortcut: GlobalHotKeyShortcut
    ) -> Result<Void, GlobalHotKeyRegistrationError> {
        guard requestedShortcut.isValid else {
            return .failure(.invalidShortcut)
        }
        guard requestedShortcut != shortcut else {
            return .success(())
        }
        if runtimeActive && isEnabled {
            let result = hotKeyManager.register(requestedShortcut)
            guard result.isSuccess else {
                runtimeStatus = hotKeyManager.registeredShortcut == shortcut
                    ? .registered
                    : .unavailable
                return result
            }
            runtimeStatus = .registered
        } else {
            runtimeStatus = isEnabled ? .configured : .disabled
        }
        shortcut = requestedShortcut
        Self.persist(requestedShortcut, to: defaults)
        return .success(())
    }

    @discardableResult
    func restoreDefault() -> Result<Void, GlobalHotKeyRegistrationError> {
        setShortcut(.default)
    }

    static func makeTestInstance(
        defaults: UserDefaults,
        hotKeyManager: HotKeyManager
    ) -> QuickCaptureShortcutSettings {
        QuickCaptureShortcutSettings(defaults: defaults, hotKeyManager: hotKeyManager)
    }

    private static func persist(_ shortcut: GlobalHotKeyShortcut, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: Keys.shortcut)
    }

    private enum Keys {
        static let enabled = "settings.quickCaptureShortcutEnabled"
        static let shortcut = "settings.quickCaptureShortcut"
    }
}

private extension Result where Success == Void, Failure == GlobalHotKeyRegistrationError {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
