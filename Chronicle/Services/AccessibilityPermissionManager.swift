//
//  AccessibilityPermissionManager.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/4.
//

import AppKit
import ApplicationServices
import Foundation

final class AccessibilityPermissionManager {
    static let shared = AccessibilityPermissionManager()

    private init() {}

    var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    func requestPermission(prompt: Bool) -> Bool {
        guard !AppRuntime.disablesSystemPrompts else {
            return isTrusted
        }
        if prompt {
            TelemetryService.shared.increment("accessibility_permission_prompted")
        }
        let options: NSDictionary = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ]
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    func openSystemSettings() -> Bool {
        guard !AppRuntime.disablesSystemPrompts else { return false }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    func requestPermissionAndOpenSystemSettings() {
        guard !AppRuntime.disablesSystemPrompts else { return }

        _ = requestPermission(prompt: true)

        guard !isTrusted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.openSystemSettings()
        }
    }

    func syncAppState(_ appState: AppState) {
        let trusted = isTrusted
        if Thread.isMainThread {
            appState.accessibilityAuthorized = trusted
        } else {
            DispatchQueue.main.async {
                appState.accessibilityAuthorized = trusted
            }
        }
    }
}
