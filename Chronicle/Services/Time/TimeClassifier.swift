import Foundation

/// An estimate computed locally from an Activity, never from screenshots or keystrokes.
/// Keep the precedence explicit. In particular, a course mentioned in email is still email.
nonisolated enum TimeClassifier {
    private static let courseCode = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])([A-Za-z]{2,5})[ -]?([0-9]{3,4}[A-Za-z]?)(?![A-Za-z0-9])"#
    )
    // Lowercase course numbers are ambiguous on their own. A numbered
    // lecture, seminar, lab or problem set immediately after the code is evidence.
    private static let numberedMaterial = try? NSRegularExpression(
        pattern: #"^[ ._–—-]+(?:l|s|lec|sem|wk|week|lab|ps|pset|hw)[ _-]?[0-9]{1,2}(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let nonCourses: Set<String> = [
        "HTTP", "HTTPS", "ISO", "IMG", "DSC", "PDF", "MP", "USB", "SQL", "API", "IEEE",
        "RFC", "NPM", "AMD", "RTX", "GTX", "INTEL", "WIN", "MAC", "DOC", "XLS", "ERR",
        "PAGE", "ERROR", "CVE", "GMT", "UTC", "BUILD", "WWDC", "TEST", "FILE", "NOTE", "ISSUE",
        "PR", "BUG", "FIX", "GET", "POST", "PUT", "PATCH", "TASK", "JIRA", "TICKET", "PULL",
        "INT", "UTF", "SHA", "RGB", "PNG", "JPEG", "HEIC", "MOV", "RAW"
    ]
    private static let courseContext = [
        "lecture", "moodle", "seminar", "tutorial", "lesson ", "syllabus", "problem set",
        "_notes.pdf", "past paper", "exam paper", "homework", "canvas lms", "blackboard learn",
        "coursera", "khan academy", "mit opencourseware", "panopto", "echo360",
        "讲义", "课件", "网课", "公开课", "课程", "课堂", "教材", "期末复习", "作业", "慕课", "考研"
    ]
    // Respect filename delimiters as well as word boundaries. Broad substring searches
    // turn Discourse into a course, TEDx into edX, and every Google Slides deck into study.
    private static let courseWords = try? NSRegularExpression(
        pattern: #"(?<![a-z])(?:(?<!of )course(?:s|work)?|edx|revision(?! history)|assignments?|(?<!google )slides)(?![a-z])"#
    )
    private static let learningTopics: [(TimeTopic, [String])] = [
        (.machineLearning, ["machine learning", "deep learning", "neural network", "reinforcement learning",
                            "机器学习", "深度学习", "神经网络", "强化学习"]),
        (.quantum, ["quantum mechanics", "quantum computing", "quantum physics", "quantum theory",
                    "quantum information", "quantum computation", "quantum optics", "quantum field theory", "量子"]),
        (.statistics, ["mathematical statistics", "probability theory", "statistical inference",
                       "maximum likelihood estimation", "数理统计", "概率论", "统计推断"])
    ]

    private static let codingApps: Set<String> = [
        "xcode", "code", "visual studio code", "visual studio code - insiders", "cursor", "zed", "sublime text",
        "rstudio", "positron", "pycharm", "intellij idea", "webstorm", "android studio", "jupyterlab",
        "matlab", "eclipse", "nova", "clion", "rustrover", "windsurf", "rider", "goland"
    ]
    private static let practiceApps: Set<String> = [
        "anki", "duolingo", "quizlet", "开口练", "多邻国", "扇贝单词", "百词斩", "kaikou"
    ]
    private static let mailApps: Set<String> = [
        "mail", "邮件", "microsoft outlook", "outlook", "spark mail", "airmail", "thunderbird", "canary mail"
    ]
    private static let chatApps: Set<String> = [
        "slack", "messages", "信息", "微信", "wechat", "whatsapp", "telegram", "飞书", "lark",
        "microsoft teams", "钉钉", "dingtalk", "discord", "teams", "qq", "企业微信"
    ]
    private static let projectName = try? NSRegularExpression(
        pattern: #"^[\p{L}\p{N}][\p{L}\p{N}_. +\-]{0,54}$"#
    )
    private static let repository = try? NSRegularExpression(
        pattern: #"(?<![\w/.-])([a-zA-Z0-9-]{1,39}/[a-zA-Z0-9_.-]{1,60})(?![\w/.-])"#
    )

    static func readable(_ title: String?) -> String? {
        guard let value = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, !value.hasPrefix("sha256:"), !value.hasPrefix("length:") else { return nil }
        return String(value.prefix(512))
    }

    static func label(for row: ActivityRow, tag: String?) -> TimeLabel {
        let fallback = TimeSubject.application(row.appName)
        if row.isIdle { return TimeLabel(kind: .idle, subject: fallback, basis: .idle) }
        let app = row.appName.lowercased()
        let title = readable(row.windowTitle) ?? ""
        let text = title.lowercased()
        // The legacy database seeds every Safari/Chrome/Edge row as Study/Research and
        // every IDE row as Coding. Neither default is evidence about a particular tab.
        let isSeed = row.userTagOverrideId == nil && row.ruleTagId == nil &&
            row.bundleId.flatMap { DatabaseService.defaultAppMappings[$0]?.tagName } == tag
        let context = isSeed ? nil : tag?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let tag = context, !tag.isEmpty, let explicit = tagLabel(tag) { return explicit }
        func result(_ kind: TimeKind, _ subject: TimeSubject, _ reason: EstimateBasis) -> TimeLabel {
            // A descriptive custom tag can name a project without a category prefix. Generic
            // application tags (e.g. Browsing) must not obscure more specific course evidence.
            if case .application = subject, let name = context, !name.isEmpty, !genericTags.contains(name.lowercased()) {
                return TimeLabel(kind: kind, subject: .named(name), basis: .tag)
            }
            return TimeLabel(kind: kind, subject: subject, basis: reason)
        }

        if mailApps.contains(app) || row.bundleId == "com.apple.mail" {
            return result(.light, .topic(.mail), .app)
        }
        if chatApps.contains(app) { return result(.light, .topic(.messaging), .app) }
        if ["zoom.us", "zoom", "facetime", "腾讯会议", "webex"].contains(app) {
            return result(.light, .topic(.meeting), .app)
        }
        if ["calendar", "日历", "reminders", "提醒事项", "contacts", "通讯录"].contains(app) {
            return result(.light, fallback, .app)
        }
        if practiceApps.contains(app) { return result(.practice, fallback, .app) }
        if ["music", "音乐", "spotify", "网易云音乐", "qq音乐"].contains(app) {
            return result(.leisure, .topic(.music), .app)
        }
        if ["steam", "minecraft", "chess", "国际象棋"].contains(app) {
            return result(.leisure, .topic(.games), .app)
        }
        if ["netflix", "tv", "抖音", "tiktok"].contains(app) {
            return result(.leisure, .topic(.video), .app)
        }

        if !text.isEmpty {
            let site = text.replacingOccurrences(of: " — ", with: " - ")
                .replacingOccurrences(of: " – ", with: " - ").replacingOccurrences(of: " | ", with: " - ")
            if has(site, [" - gmail", " - outlook", "收件箱", "outlook.live.com"]) ||
                site.hasPrefix("gmail - ") || site.hasPrefix("outlook - ") {
                return result(.light, .topic(.mail), .title)
            }
            if has(site, [" - whatsapp", " - slack", " - discord", " - microsoft teams", "telegram web", "网页版微信"]) ||
                ["whatsapp - ", "slack - ", "discord - ", "microsoft teams - "].contains(where: site.hasPrefix) {
                return result(.light, .topic(.messaging), .title)
            }
            if has(text, ["google meet", "zoom meeting", "meet.google.com", "腾讯会议"]) {
                return result(.light, .topic(.meeting), .title)
            }
            if has(text, ["netflix", "disney+", "prime video", "tiktok", " - 抖音"]) {
                return result(.leisure, .topic(.video), .title)
            }
            if has(text, ["github", "gitlab"]) {
                if let match = repository?.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                   let range = Range(match.range(at: 1), in: title) {
                    return result(.project, .named(String(title[range])), .title)
                }
                return result(.project, .topic(.programming), .title)
            }
            // A presentation title alone is weak evidence, especially in a slide editor.
            let coursePage = has(text, courseContext) || (!text.contains("google slides") &&
                courseWords?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil)
            if let code = course(in: title, hasContext: coursePage) {
                return result(.study, .named(code), .title)
            }
            if has(text, ["leetcode", "力扣", "duolingo", "quizlet", "flashcards", "听力练习",
                          "口语练习", "typing practice", "ankiweb", "codewars", "hackerrank"]) {
                return result(.practice, .topic(.practice), .title)
            }
            if let topic = learningTopic(in: text) {
                return result(.study, .topic(topic), .title)
            }
            if coursePage, title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains("ML") {
                return result(.study, .topic(.machineLearning), .title)
            }
            if coursePage { return result(.study, .topic(.course), .title) }
            if has(text, ["arxiv", "openreview", "google scholar", "学术搜索", "semantic scholar", "pubmed",
                          "proceedings of", "researchgate", "jstor", "springerlink"]) {
                return result(.study, .topic(.research), .title)
            }
            if has(text, ["jupyter", "google colab", "colaboratory", "stack overflow", "developer documentation"]) {
                return result(.project, .topic(.programming), .title)
            }
            if has(text, ["overleaf", "google docs", "google sheets", "google slides", "谷歌文档", "腾讯文档"]) {
                return result(.project, .topic(.writing), .title)
            }
            if has(text, ["youtube", "哔哩哔哩", "bilibili", "twitch", "优酷", "爱奇艺"]) {
                return result(.leisure, .topic(.video), .title)
            }
            if has(text, ["instagram", "facebook", "微博", "小红书", "twitter", " / x", "reddit"]) {
                return result(.leisure, .topic(.social), .title)
            }
        }
        if codingApps.contains(app) || row.bundleId == "com.apple.dt.Xcode" {
            if let name = editorProject(app: app, title: title) {
                return result(.project, .named(name), .title)
            }
            return result(.project, fallback, .app)
        }
        switch app {
        case "codex", "terminal", "终端", "iterm2", "iterm", "ghostty", "warp", "figma", "sketch",
             "blender", "adobe photoshop", "final cut pro", "logic pro", "affinity designer":
            return result(.project, fallback, .app)
        case "pages", "numbers", "keynote", "microsoft word", "microsoft powerpoint", "microsoft excel",
             "texshop", "typora", "scrivener", "ulysses", "obsidian":
            return result(.project, fallback, .app)
        case "zotero", "mendeley reference manager", "papers", "studyroom":
            return result(.study, .topic(.research), .app)
        case "youtube", "bilibili", "哔哩哔哩":
            return result(.leisure, .topic(.video), .app)
        default:
            return result(.other, fallback, .unclear)
        }
    }

    private static let genericTags: Set<String> = ["browsing", "browsers", "browser", "web", "浏览", "网页浏览",
                                                   "productivity", "参考", "uncategorized", "未分类"]
    private static let kindNames: [String: TimeKind] = [
        "study": .study, "learning": .study, "education": .study, "research": .study,
        "学习": .study, "课程": .study, "科研": .study, "研究": .study,
        "project": .project, "work": .project, "deep work": .project, "development": .project, "coding": .project,
        "项目": .project, "工作": .project, "开发": .project, "深度工作": .project,
        "practice": .practice, "练习": .practice, "训练": .practice,
        "light": .light, "admin": .light, "email": .light, "communication": .light, "meetings": .light,
        "浅度工作": .light, "事务": .light, "实务": .light, "沟通": .light, "邮件": .light,
        "leisure": .leisure, "entertainment": .leisure, "social": .leisure, "休闲": .leisure, "娱乐": .leisure,
        "other": .other, "其他": .other
    ]

    /// Ordinary tags remain usable. A kind prefix is an optional high-priority correction,
    /// persisted by the existing encrypted Tags and Rules store.
    private static func tagLabel(_ name: String) -> TimeLabel? {
        let parts = name.split(separator: "/", maxSplits: 1).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let key = parts.first, let kind = kindNames[key.lowercased()] {
            let label = parts.count == 2 && !parts[1].isEmpty ? parts[1] : key
            return TimeLabel(kind: kind, subject: .named(label), basis: .tag)
        }
        if let code = course(in: name, hasContext: true) {
            return TimeLabel(kind: .study, subject: .named(code), basis: .tag)
        }
        if let topic = learningTopic(in: name.lowercased()) {
            return TimeLabel(kind: .study, subject: .topic(topic), basis: .tag)
        }
        return nil
    }

    private static func learningTopic(in lowercase: String) -> TimeTopic? {
        let words = lowercase.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        return learningTopics.first { has(words, $0.1) }?.0
    }

    private static func has(_ text: String, _ terms: [String]) -> Bool {
        terms.contains { text.contains($0) }
    }

    private static func course(in title: String, hasContext: Bool) -> String? {
        guard let courseCode else { return nil }
        let text = title.lowercased()
        if !hasContext && has(text, ["flight tracker", "flight status", "航班", "bad gateway", "404 error",
                                     "not found", "access denied", "server error"]) { return nil }
        // Filenames and browser titles often prefix the actual course with a document
        // number or image identifier. Skip those tokens and keep searching.
        for match in courseCode.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
            guard let prefix = Range(match.range(at: 1), in: title),
                  let number = Range(match.range(at: 2), in: title) else { continue }
            let code = title[prefix].uppercased()
            let suffix = title[number].uppercased()
            guard !nonCourses.contains(code),
                  !(1900...2099).contains(Int(suffix) ?? 0) else { continue }
            if !hasContext, title[prefix] != code {
                let rest = NSRange(number.upperBound..<title.endIndex, in: title)
                guard numberedMaterial?.firstMatch(in: title, range: rest) != nil else { continue }
            }
            return code + suffix
        }
        return nil
    }

    private static func editorProject(app: String, title: String) -> String? {
        let parts = title.replacingOccurrences(of: " — ", with: " - ")
            .replacingOccurrences(of: " – ", with: " - ").components(separatedBy: " - ")
        guard parts.count > 1 else { return nil }
        let name = app == "xcode" ? parts[0] : parts[parts.count >= 3 ? parts.count - 2 : 0]
        guard !["untitled", "welcome", "new window", "xcode", "visual studio code"].contains(name.lowercased()),
              ![".swift", ".py", ".js", ".ts", ".md", ".json", ".txt", ".ipynb"].contains(where: name.lowercased().hasSuffix),
              projectName?.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil else { return nil }
        return name
    }
}
