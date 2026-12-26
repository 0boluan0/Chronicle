import Foundation

/// Infer only *between* independent matching observations. A one-sided idle tail, a
/// recording gap, a different document, or an interruption cannot prove continued reading.
nonisolated enum TimeContext {
    private static let readingLimit: Int64 = 16 * 60
    private static let toolLimit: Int64 = 3 * 60
    private static let materialLimit: Int64 = 12 * 60

    static func resolve(_ pieces: inout [TimeSlice], boundaries: [Int64], includeReading: Bool) {
        guard pieces.count >= 3 else { return }
        let boundaries = boundaries.sorted()
        var boundary = 0
        var previousAnchor: Int?
        for index in pieces.indices {
            let current = pieces[index]
            if index > 0, pieces[index - 1].end != current.start { previousAnchor = nil }
            while boundary < boundaries.count, boundaries[boundary] <= current.start {
                previousAnchor = nil
                boundary += 1
            }
            guard isAnchor(current) else { continue }
            defer { previousAnchor = index }
            guard let previous = previousAnchor, index > previous + 1 else { continue }
            let before = pieces[previous]
            guard before.label.subject == current.label.subject,
                  before.label.kind == current.label.kind else { continue }
            let between = (previous + 1)..<index
            let duration = current.start - before.end
            if includeReading, between.count == 1, duration <= readingLimit,
               pieces[previous + 1].source.isIdle, isReading(before, current) {
                pieces[previous + 1].label = TimeLabel(kind: .study, subject: current.label.subject, basis: .reading)
            } else if duration <= materialLimit {
                var tools: Int64 = 0
                var valid = true
                for i in between {
                    if isSupportingTool(pieces[i]) {
                        tools += pieces[i].seconds
                    } else if !isGenericMaterial(pieces[i]) || current.label.kind != .study {
                        valid = false
                        break
                    }
                }
                guard valid, tools <= toolLimit else { continue }
                for i in between {
                    pieces[i].label = TimeLabel(kind: current.label.kind, subject: current.label.subject, basis: .context)
                }
            }
        }
    }

    private static func isAnchor(_ piece: TimeSlice) -> Bool {
        let label = piece.label
        return label.kind.isInvested && !isGenericMaterial(piece) && (label.basis == .title || label.basis == .tag)
    }

    private static func isGenericMaterial(_ piece: TimeSlice) -> Bool {
        piece.label.basis == .title && piece.label.subject == .topic(.course)
    }

    private static func isReading(_ left: TimeSlice, _ right: TimeSlice) -> Bool {
        guard left.label.kind == .study, left.seconds >= 60,
              left.source.bundleId == right.source.bundleId, left.source.appName == right.source.appName,
              let title = TimeClassifier.readable(left.source.windowTitle),
              title == TimeClassifier.readable(right.source.windowTitle) else { return false }
        switch left.source.appName.lowercased() {
        case "preview", "预览", "skim", "pdf expert", "zotero", "books", "图书", "adobe acrobat reader",
             "safari", "firefox", "google chrome", "chrome", "microsoft edge", "arc", "brave browser",
             "studyroom", "safari浏览器", "safari 浏览器":
            return true
        default: return false
        }
    }

    private static func isSupportingTool(_ piece: TimeSlice) -> Bool {
        guard !piece.source.isIdle, piece.label.basis == .app || piece.label.basis == .unclear else { return false }
        switch piece.source.appName.lowercased() {
        case "calculator", "计算器", "dictionary", "词典", "finder", "访达", "spotlight", "预览", "preview",
             "notes", "备忘录", "terminal", "终端", "iterm2", "ghostty", "codex", "chatgpt", "claude",
             "rstudio", "code", "visual studio code", "xcode", "cursor", "obsidian", "notion", "jupyterlab":
            return true
        case "safari", "google chrome", "chrome", "firefox", "arc", "microsoft edge", "brave browser":
            guard let title = TimeClassifier.readable(piece.source.windowTitle)?.lowercased() else { return true }
            return ["new tab", "start page", "新标签页", "起始页", "google", "chatgpt"].contains(title)
        default: return false
        }
    }
}
