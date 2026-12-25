//
//  SystemFolderPicker.swift
//  Chronicle
//
//  Created by Codex on 2026/6/22.
//

import AppKit

nonisolated struct SystemFolderPickerPresentationTicket: Equatable, Sendable {
    let id: UUID
}

/// Keeps folder selection single-flight across every Chronicle window. Without a
/// process-wide gate, a second click while a sheet is attached falls back to a
/// separate app-modal panel and the two callbacks can apply in an arbitrary order.
nonisolated struct SystemFolderPickerPresentationState: Equatable, Sendable {
    private(set) var activeTicket: SystemFolderPickerPresentationTicket?

    var isPresenting: Bool {
        activeTicket != nil
    }

    mutating func begin(
        id: UUID = UUID()
    ) -> SystemFolderPickerPresentationTicket? {
        guard activeTicket == nil else { return nil }
        let ticket = SystemFolderPickerPresentationTicket(id: id)
        activeTicket = ticket
        return ticket
    }

    mutating func finish(ticket: SystemFolderPickerPresentationTicket) -> Bool {
        guard activeTicket == ticket else { return false }
        activeTicket = nil
        return true
    }
}

@MainActor
enum SystemFolderPicker {
    private static var presentationState = SystemFolderPickerPresentationState()

    static func chooseFolder(
        prompt: String,
        onCompletion: @MainActor @escaping (URL?) -> Void
    ) {
        guard let ticket = presentationState.begin() else { return }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt

        NSApp.activate(ignoringOtherApps: true)

        let finish: @MainActor (URL?) -> Void = { url in
            guard presentationState.finish(ticket: ticket) else { return }
            onCompletion(url)
        }

        DispatchQueue.main.async {
            if let window = presentingWindow(), window.attachedSheet == nil {
                panel.beginSheetModal(for: window) { response in
                    finish(response == .OK ? panel.url : nil)
                }
                return
            }

            let response = panel.runModal()
            finish(response == .OK ? panel.url : nil)
        }
    }

    private static func presentingWindow() -> NSWindow? {
        if let keyWindow = NSApp.keyWindow, keyWindow.isVisible, !(keyWindow is NSPanel) {
            return keyWindow
        }
        if let mainWindow = NSApp.mainWindow, mainWindow.isVisible, !(mainWindow is NSPanel) {
            return mainWindow
        }
        return NSApp.orderedWindows.first {
            $0.isVisible && !$0.isMiniaturized && !($0 is NSPanel)
        }
    }
}
