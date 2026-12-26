//
//  GlobalShortcutRecorder.swift
//  Chronicle
//

import AppKit
import Carbon
import SwiftUI

struct GlobalShortcutRecorder: View {
    let shortcut: GlobalHotKeyShortcut
    let isRecording: Bool
    let onBeginRecording: () -> Void
    let onCancel: () -> Void
    let onInvalid: () -> Void
    let onRecord: (GlobalHotKeyShortcut) -> Void

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Button(action: isRecording ? onCancel : onBeginRecording) {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    Image(systemName: isRecording ? "keyboard.badge.ellipsis" : "keyboard")
                    Text(isRecording ? L("preferences.shortcut.recording") : shortcut.displayName)
                        .font(.body.monospaced().weight(.semibold))
                }
                .frame(minWidth: 116)
            }
            .buttonStyle(.borderedProminent)
            .tint(isRecording ? DesignSystem.StatusTone.warning.buttonFill : DesignSystem.StatusTone.info.buttonFill)
            .accessibilityLabel(L("preferences.shortcut.recorder.accessibility_label"))
            .accessibilityValue(
                isRecording
                    ? L("preferences.shortcut.recording")
                    : shortcut.displayName
            )
            .accessibilityHint(L("preferences.shortcut.recorder.accessibility_hint"))
            .accessibilityIdentifier("preferences.quickCaptureShortcut.recorder")

            if isRecording {
                Button("actions.cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("preferences.quickCaptureShortcut.cancelRecording")
            }
        }
        .background {
            GlobalShortcutKeyCaptureView(
                isActive: isRecording,
                onCancel: onCancel,
                onInvalid: onInvalid,
                onRecord: onRecord
            )
            .frame(width: 1, height: 1)
            .opacity(0.001)
        }
    }
}

private struct GlobalShortcutKeyCaptureView: NSViewRepresentable {
    let isActive: Bool
    let onCancel: () -> Void
    let onInvalid: () -> Void
    let onRecord: (GlobalHotKeyShortcut) -> Void

    func makeNSView(context: Context) -> GlobalShortcutCaptureNSView {
        let view = GlobalShortcutCaptureNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: GlobalShortcutCaptureNSView, context: Context) {
        configure(nsView)
        guard isActive else {
            if nsView.window?.firstResponder === nsView {
                nsView.window?.makeFirstResponder(nil)
            }
            return
        }
        DispatchQueue.main.async { [weak nsView] in
            guard let nsView, nsView.isActive else { return }
            nsView.window?.makeFirstResponder(nsView)
        }
    }

    private func configure(_ view: GlobalShortcutCaptureNSView) {
        view.isActive = isActive
        view.onCancel = onCancel
        view.onInvalid = onInvalid
        view.onRecord = onRecord
    }
}

private final class GlobalShortcutCaptureNSView: NSView {
    var isActive = false
    var onCancel: (() -> Void)?
    var onInvalid: (() -> Void)?
    var onRecord: ((GlobalHotKeyShortcut) -> Void)?

    override var acceptsFirstResponder: Bool { isActive }

    override func keyDown(with event: NSEvent) {
        guard capture(event) else {
            super.keyDown(with: event)
            return
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        capture(event) || super.performKeyEquivalent(with: event)
    }

    private func capture(_ event: NSEvent) -> Bool {
        guard isActive, event.type == .keyDown else { return false }
        if event.keyCode == UInt16(kVK_Escape) {
            onCancel?()
            return true
        }
        guard let shortcut = GlobalHotKeyShortcut.recordingCandidate(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) else {
            NSSound.beep()
            onInvalid?()
            return true
        }
        onRecord?(shortcut)
        return true
    }
}
