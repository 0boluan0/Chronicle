//
//  LaunchAtLoginManager.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/4.
//

import Foundation
import ServiceManagement

enum LaunchAtLoginStatus: Equatable {
    case enabled
    case disabled
    case requiresApproval

    var isEffectivelyEnabled: Bool {
        self == .enabled
    }

    var isRegisteredOrPending: Bool {
        self != .disabled
    }
}

final class LaunchAtLoginManager {
    static let shared = LaunchAtLoginManager()

    #if DEBUG
    enum UITestAction: Equatable {
        case register
        case unregister
        case openSystemSettings
    }
    #endif

    private enum Backend {
        case system
        #if DEBUG
        case uiTest(status: LaunchAtLoginStatus, actions: [UITestAction])
        #endif
    }

    private var backend: Backend

    private init() {
        #if DEBUG
        if AppRuntime.isUITestMode {
            backend = .uiTest(
                status: Self.status(for: AppRuntime.uiTestLaunchAtLoginStatus ?? .disabled),
                actions: []
            )
            return
        }
        #endif
        backend = .system
    }

    #if DEBUG
    init(uiTestStatus: LaunchAtLoginStatus) {
        backend = .uiTest(status: uiTestStatus, actions: [])
    }

    var uiTestActions: [UITestAction] {
        guard case .uiTest(_, let actions) = backend else { return [] }
        return actions
    }

    private static func status(
        for fixture: AppRuntime.UITestLaunchAtLoginStatus
    ) -> LaunchAtLoginStatus {
        switch fixture {
        case .disabled: .disabled
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        }
    }
    #endif

    func currentStatus() -> LaunchAtLoginStatus {
        switch backend {
        case .system:
            switch SMAppService.mainApp.status {
            case .enabled:
                return .enabled
            case .requiresApproval:
                return .requiresApproval
            case .notFound:
                return .disabled
            case .notRegistered:
                return .disabled
            @unknown default:
                return .disabled
            }
        #if DEBUG
        case .uiTest(let status, _):
            return status
        #endif
        }
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginStatus {
        switch backend {
        case .system:
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return currentStatus()
        #if DEBUG
        case .uiTest(_, var actions):
            let status: LaunchAtLoginStatus = enabled ? .enabled : .disabled
            actions.append(enabled ? .register : .unregister)
            backend = .uiTest(status: status, actions: actions)
            return status
        #endif
        }
    }

    func openSystemSettings() {
        switch backend {
        case .system:
            SMAppService.openSystemSettingsLoginItems()
        #if DEBUG
        case .uiTest(let status, var actions):
            actions.append(.openSystemSettings)
            backend = .uiTest(status: status, actions: actions)
        #endif
        }
    }

    @discardableResult
    func syncAppState(_ appState: AppState) -> LaunchAtLoginStatus {
        let status = currentStatus()
        appState.launchAtLoginEnabled = status.isEffectivelyEnabled
        return status
    }
}
