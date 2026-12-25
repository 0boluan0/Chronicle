//
//  HotKeyManager.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/4.
//

import Carbon
import Foundation

enum GlobalHotKeyRegistrationError: Error, Equatable {
    case invalidShortcut
    case eventHandlerUnavailable
    case shortcutUnavailable(previousRestored: Bool)
}

final class HotKeyManager {
    static let shared = HotKeyManager()

    var onHotKeyPressed: (() -> Void)?
    private(set) var registeredShortcut: GlobalHotKeyShortcut?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var handlerUPP: EventHandlerUPP?
    private let registrationStatusProvider: ((GlobalHotKeyShortcut) -> OSStatus)?

    private init(registrationStatusProvider: ((GlobalHotKeyShortcut) -> OSStatus)? = nil) {
        self.registrationStatusProvider = registrationStatusProvider
    }

    @discardableResult
    func register(
        _ shortcut: GlobalHotKeyShortcut
    ) -> Result<Void, GlobalHotKeyRegistrationError> {
        guard shortcut.isValid else {
            return .failure(.invalidShortcut)
        }
        if registeredShortcut == shortcut,
           hotKeyRef != nil || registrationStatusProvider != nil {
            return .success(())
        }

        let handlerStatus = installEventHandlerIfNeeded()
        guard handlerStatus == noErr else {
            AppLogger.log("HotKey install handler failed status=\(handlerStatus)", category: "ui")
            return .failure(.eventHandlerUnavailable)
        }

        let previousShortcut = registeredShortcut
        unregisterHotKeyOnly()
        let registerStatus = registerHotKey(shortcut)
        guard registerStatus == noErr else {
            AppLogger.log("HotKey register failed status=\(registerStatus)", category: "ui")
            var previousRestored = false
            if let previousShortcut {
                let restoreStatus = registerHotKey(previousShortcut)
                previousRestored = restoreStatus == noErr
                if !previousRestored {
                    AppLogger.log(
                        "HotKey previous shortcut restore failed status=\(restoreStatus)",
                        category: "ui"
                    )
                }
            }
            return .failure(.shortcutUnavailable(previousRestored: previousRestored))
        }
        return .success(())
    }

    private func installEventHandlerIfNeeded() -> OSStatus {
        if registrationStatusProvider != nil || handlerRef != nil {
            return noErr
        }

        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.onHotKeyPressed?()
            return noErr
        }
        handlerUPP = handler

        let target = GetApplicationEventTarget()
        let installStatus = InstallEventHandler(
            target,
            handler,
            1,
            &eventSpec,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        return installStatus
    }

    private func registerHotKey(_ shortcut: GlobalHotKeyShortcut) -> OSStatus {
        if let registrationStatusProvider {
            let status = registrationStatusProvider(shortcut)
            if status == noErr { registeredShortcut = shortcut }
            return status
        }
        let target = GetApplicationEventTarget()
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D4B4D52), id: UInt32(1))
        let registerStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            target,
            0,
            &hotKeyRef
        )
        if registerStatus == noErr { registeredShortcut = shortcut }
        return registerStatus
    }

    func unregister() {
        unregisterHotKeyOnly()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        handlerUPP = nil
    }

    private func unregisterHotKeyOnly() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        registeredShortcut = nil
    }

    static func makeTestInstance(
        registrationStatusProvider: @escaping (GlobalHotKeyShortcut) -> OSStatus
    ) -> HotKeyManager {
        HotKeyManager(registrationStatusProvider: registrationStatusProvider)
    }
}
