//
//  GlobalHotKeyShortcut.swift
//  Chronicle
//

import AppKit
import Carbon
import Foundation

struct GlobalHotKeyShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    static let `default` = GlobalHotKeyShortcut(
        validatedKeyCode: UInt32(kVK_ANSI_M),
        modifiers: UInt32(optionKey | cmdKey),
        keyLabel: "M"
    )

    init?(keyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        let candidate = GlobalHotKeyShortcut(
            validatedKeyCode: keyCode,
            modifiers: modifiers,
            keyLabel: Self.normalizedKeyLabel(keyLabel)
        )
        guard candidate.isValid else { return nil }
        self = candidate
    }

    var isValid: Bool {
        guard keyCode <= UInt32(UInt16.max),
              !Self.disallowedKeyCodes.contains(keyCode),
              !keyLabel.isEmpty,
              Self.normalizedKeyLabel(keyLabel) == keyLabel,
              keyLabel.count <= Self.maximumKeyLabelCharacters,
              keyLabel.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }) else {
            return false
        }
        let normalizedModifiers = modifiers & Self.supportedModifierMask
        guard normalizedModifiers == modifiers else { return false }
        let modifierCount = [
            UInt32(controlKey),
            UInt32(optionKey),
            UInt32(shiftKey),
            UInt32(cmdKey),
        ].reduce(into: 0) { count, modifier in
            if normalizedModifiers & modifier != 0 { count += 1 }
        }
        let hasPrimaryModifier = normalizedModifiers
            & UInt32(controlKey | optionKey | cmdKey) != 0
        return modifierCount >= 2 && hasPrimaryModifier
    }

    var displayName: String {
        var value = ""
        if modifiers & UInt32(controlKey) != 0 { value += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { value += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { value += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { value += "⌘" }
        return value + keyLabel
    }

    var appKitModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    static func recordingCandidate(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?
    ) -> GlobalHotKeyShortcut? {
        let label = displayLabel(
            keyCode: UInt32(keyCode),
            charactersIgnoringModifiers: charactersIgnoringModifiers
        )
        return GlobalHotKeyShortcut(
            keyCode: UInt32(keyCode),
            modifiers: carbonModifiers(from: modifierFlags),
            keyLabel: label
        )
    }

    private init(validatedKeyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        keyCode = validatedKeyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return modifiers
    }

    private static func displayLabel(
        keyCode: UInt32,
        charactersIgnoringModifiers: String?
    ) -> String {
        if let specialLabel = specialKeyLabels[keyCode] {
            return specialLabel
        }
        let printable = (charactersIgnoringModifiers ?? "")
            .unicodeScalars
            .filter {
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.whitespacesAndNewlines.contains($0)
            }
        let label = String(String.UnicodeScalarView(printable)).uppercased()
        if !label.isEmpty {
            return String(label.prefix(maximumKeyLabelCharacters))
        }
        return standardKeyLabels[keyCode] ?? "Key \(keyCode)"
    }

    private static func normalizedKeyLabel(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maximumKeyLabelCharacters))
    }

    private static let maximumKeyLabelCharacters = 8
    private static let supportedModifierMask = UInt32(controlKey | optionKey | shiftKey | cmdKey)
    private static let disallowedKeyCodes: Set<UInt32> = [
        UInt32(kVK_Escape),
        UInt32(kVK_Command), UInt32(kVK_RightCommand),
        UInt32(kVK_Shift), UInt32(kVK_RightShift),
        UInt32(kVK_Option), UInt32(kVK_RightOption),
        UInt32(kVK_Control), UInt32(kVK_RightControl),
        UInt32(kVK_CapsLock), UInt32(kVK_Function),
    ]

    private static let specialKeyLabels: [UInt32: String] = [
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "Return",
        UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Delete): "Delete",
        UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑",
        UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_Home): "Home",
        UInt32(kVK_End): "End",
        UInt32(kVK_PageUp): "PageUp",
        UInt32(kVK_PageDown): "PageDown",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2",
        UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10",
        UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14",
        UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18",
        UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20",
    ]

    private static let standardKeyLabels: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B",
        UInt32(kVK_ANSI_C): "C", UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H",
        UInt32(kVK_ANSI_I): "I", UInt32(kVK_ANSI_J): "J",
        UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N",
        UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T",
        UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_V): "V",
        UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
    ]
}
