import AppKit

enum ClipboardService {
    typealias Writer = (String) -> Bool

    static func copy(_ value: String) -> Bool {
        copy(value) { value in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.setString(value, forType: .string)
        }
    }

    static func copy(_ value: String, using writer: Writer) -> Bool {
        guard !value.isEmpty else { return false }
        return writer(value)
    }
}
