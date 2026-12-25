//
//  ReportTemplatePreset.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/25.
//

import CryptoKit
import Foundation

enum ReportTemplatePreset: String, CaseIterable, Identifiable {
    case retrospective
    case burnout
    case billing

    var id: String { rawValue }

    static let defaultLanguageIdentifier = "en"
    static let simplifiedChineseLanguageIdentifier = "zh-Hans"

    /// Replaces only exact, unedited templates shipped before the descriptive-language
    /// boundary. User-authored templates are left byte-for-byte unchanged.
    static func migratingLegacyDailyTemplate(_ template: String) -> String {
        localizedDailyTemplate(migrating: template, to: defaultLanguageIdentifier)
    }

    static func migratingLegacyWeeklyTemplate(_ template: String) -> String {
        localizedWeeklyTemplate(migrating: template, to: defaultLanguageIdentifier)
    }

    /// Moves only exact Chronicle presets—current or previously shipped—to the
    /// requested language. Any user-edited template remains byte-for-byte intact.
    static func localizedDailyTemplate(migrating template: String, to languageIdentifier: String) -> String {
        guard let preset = matchingDailyPreset(for: template) else {
            return template
        }
        return preset.dailyTemplate(languageIdentifier: languageIdentifier)
    }

    static func localizedWeeklyTemplate(migrating template: String, to languageIdentifier: String) -> String {
        guard let preset = matchingWeeklyPreset(for: template) else {
            return template
        }
        return preset.weeklyTemplate(languageIdentifier: languageIdentifier)
    }

    static func matchingDailyPreset(for template: String) -> Self? {
        allCases.first { preset in
            preset.dailyTemplate == template ||
                preset.dailyTemplate(languageIdentifier: simplifiedChineseLanguageIdentifier) == template
        } ?? legacyDailyPreset(matching: template)
    }

    static func matchingWeeklyPreset(for template: String) -> Self? {
        allCases.first { preset in
            preset.weeklyTemplate == template ||
                preset.weeklyTemplate(languageIdentifier: simplifiedChineseLanguageIdentifier) == template
        } ?? legacyWeeklyPreset(matching: template)
    }

    private static func legacyDailyPreset(matching template: String) -> Self? {
        switch fingerprint(template) {
        case "68e3e7a0ab5458be33050a151db897d1553a7ce75786eeed77f85cd90d35eb74": return .retrospective
        case "b306268283ccfa87a3d929618c38dd62d50d0a779a9bb89cfb3c47a0f641490d": return .retrospective
        case "e0ae019600b52f2353e472e0aa0054c6bf4fee59fe3e1f1809a0b253ded415a8": return .retrospective
        case "41a450be3ef6c51a5edd7778ed941d9368c74e1476c7ae0466b3b3b158297cf2": return .burnout
        case "cfe977ba028c1222a860684a4bfa740845cdeac24e2f97da47918668171ce09e": return .billing
        case "66a458edf303d02e669968286931d9d559c86e4d87638347c7946142c9033089": return .billing
        default: return nil
        }
    }

    private static func legacyWeeklyPreset(matching template: String) -> Self? {
        switch fingerprint(template) {
        case "7f4527601d3f394fa106f2eaefa37f00468844252eeba82a84eadf789dccfb40": return .retrospective
        case "f80de02f293c6e1f1e417021911512d1d706fec44f837d6c279511d7c630b026": return .retrospective
        case "2b52c9b75ac0933a169e3741a49e063532f5cb0c483d67c453058a9a4fa41d5c": return .retrospective
        case "82c410b5af8a6e24430c5abf2225cec2da06b755be18e126467479e479aef959": return .burnout
        case "4f7f82de1e8de6fdb8a982d2395c63ead1e635edede73515e45684bc77899715": return .billing
        case "4f15dbccc69d2e561b884b3782a937a513249f2d61fdcd547c138b0c9c004819": return .billing
        default: return nil
        }
    }

    private static func fingerprint(_ template: String) -> String {
        SHA256.hash(data: Data(template.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    var titleKey: String {
        switch self {
        case .retrospective:
            return "reports.template_presets.retro"
        case .burnout:
            return "reports.template_presets.burnout"
        case .billing:
            return "reports.template_presets.billing"
        }
    }

    var dailyTemplate: String {
        switch self {
        case .retrospective:
            return """
            # Daily Review - {{date}}

            ## Snapshot
            - Total: {{total_time}}
            - Active: {{active_time}}
            - Idle: {{idle_time}}
            - Sessions: {{sessions_count}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Top Apps
            {{top_apps_table}}

            ## Top Tags (Sessions)
            {{top_tags_session_table}}

            ## Marker Notes
            {{markers_list}}

            ## Marker Sessions
            {{marker_spans}}

            ## Timeline
            {{timeline_bullets}}

            ## Notes
            {{notes}}
            """
        case .burnout:
            return """
            # Daily Activity Pattern - {{date}}

            ## Observed Time
            - Active: {{active_time}}
            - Idle: {{idle_time}}
            - Sessions: {{sessions_count}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Top Tags (Sessions)
            {{top_tags_session_table}}

            ## Top Apps
            {{top_apps_table}}

            ## Marker Notes
            {{markers_list}}

            ## Notes
            {{notes}}
            """
        case .billing:
            return """
            # Daily Tagged Activity - {{date}}

            ## Observed Time
            - Active observed: {{active_time}}
            - Total observed: {{total_time}}
            - Sessions: {{sessions_count}}

            ## Activity by Tag (Session Count)
            {{top_tags_session_table}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Tag Distribution
            {{top_tags_table}}

            ## Marker Sessions
            {{marker_spans}}

            ## Observed Timeline
            {{timeline_bullets}}

            ## User Notes
            {{notes}}
            """
        }
    }

    func dailyTemplate(languageIdentifier: String) -> String {
        languageIdentifier == Self.simplifiedChineseLanguageIdentifier
            ? simplifiedChineseDailyTemplate
            : dailyTemplate
    }

    var weeklyTemplate: String {
        switch self {
        case .retrospective:
            return """
            # Weekly Review - {{week_range}} ({{week_id}})

            ## Snapshot
            - Total: {{total_time}}
            - Active: {{active_time}}
            - Idle: {{idle_time}}
            - Sessions: {{sessions_count}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Top Apps
            {{top_apps_table}}

            ## Top Tags (Sessions)
            {{top_tags_session_table}}

            ## Marker Highlights
            {{markers_list}}

            ## Marker Sessions
            {{marker_spans}}

            ## Notes
            {{notes}}
            """
        case .burnout:
            return """
            # Weekly Activity Pattern - {{week_range}} ({{week_id}})

            ## Observed Time
            - Active: {{active_time}}
            - Idle: {{idle_time}}
            - Sessions: {{sessions_count}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Top Tags (Sessions)
            {{top_tags_session_table}}

            ## Marker Highlights
            {{markers_list}}

            ## Notes
            {{notes}}
            """
        case .billing:
            return """
            # Weekly Tagged Activity - {{week_range}} ({{week_id}})

            ## Observed Time
            - Active observed: {{active_time}}
            - Total observed: {{total_time}}
            - Sessions: {{sessions_count}}

            ## Activity by Tag (Session Count)
            {{top_tags_session_table}}

            ## Longer Activity Blocks
            {{long_activity_blocks}}

            ## Higher Switch-Frequency Periods
            {{high_switch_frequency_periods}}

            ## Top Tags (Duration)
            {{top_tags_table}}

            ## Marker Sessions
            {{marker_spans}}

            ## User Notes
            {{notes}}
            """
        }
    }

    func weeklyTemplate(languageIdentifier: String) -> String {
        languageIdentifier == Self.simplifiedChineseLanguageIdentifier
            ? simplifiedChineseWeeklyTemplate
            : weeklyTemplate
    }

    private var simplifiedChineseDailyTemplate: String {
        switch self {
        case .retrospective:
            return """
            # 每日复盘 - {{date}}

            ## 概览
            - 总计：{{total_time}}
            - 活跃：{{active_time}}
            - 闲置：{{idle_time}}
            - 会话：{{sessions_count}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 常用应用
            {{top_apps_table}}

            ## 常用标签（会话数）
            {{top_tags_session_table}}

            ## 标记笔记
            {{markers_list}}

            ## 标记区间
            {{marker_spans}}

            ## 时间线
            {{timeline_bullets}}

            ## 备注
            {{notes}}
            """
        case .burnout:
            return """
            # 每日活动模式 - {{date}}

            ## 已观察时间
            - 活跃：{{active_time}}
            - 闲置：{{idle_time}}
            - 会话：{{sessions_count}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 常用标签（会话数）
            {{top_tags_session_table}}

            ## 常用应用
            {{top_apps_table}}

            ## 标记笔记
            {{markers_list}}

            ## 备注
            {{notes}}
            """
        case .billing:
            return """
            # 每日标签活动 - {{date}}

            ## 已观察时间
            - 活跃记录：{{active_time}}
            - 总记录：{{total_time}}
            - 会话：{{sessions_count}}

            ## 按标签统计的活动（会话数）
            {{top_tags_session_table}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 标签分布
            {{top_tags_table}}

            ## 标记区间
            {{marker_spans}}

            ## 活动时间线
            {{timeline_bullets}}

            ## 用户备注
            {{notes}}
            """
        }
    }

    private var simplifiedChineseWeeklyTemplate: String {
        switch self {
        case .retrospective:
            return """
            # 每周复盘 - {{week_range}}（{{week_id}}）

            ## 概览
            - 总计：{{total_time}}
            - 活跃：{{active_time}}
            - 闲置：{{idle_time}}
            - 会话：{{sessions_count}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 常用应用
            {{top_apps_table}}

            ## 常用标签（会话数）
            {{top_tags_session_table}}

            ## 标记摘要
            {{markers_list}}

            ## 标记区间
            {{marker_spans}}

            ## 备注
            {{notes}}
            """
        case .burnout:
            return """
            # 每周活动模式 - {{week_range}}（{{week_id}}）

            ## 已观察时间
            - 活跃：{{active_time}}
            - 闲置：{{idle_time}}
            - 会话：{{sessions_count}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 常用标签（会话数）
            {{top_tags_session_table}}

            ## 标记摘要
            {{markers_list}}

            ## 备注
            {{notes}}
            """
        case .billing:
            return """
            # 每周标签活动 - {{week_range}}（{{week_id}}）

            ## 已观察时间
            - 活跃记录：{{active_time}}
            - 总记录：{{total_time}}
            - 会话：{{sessions_count}}

            ## 按标签统计的活动（会话数）
            {{top_tags_session_table}}

            ## 较长活动区间
            {{long_activity_blocks}}

            ## 切换频率较高的时段
            {{high_switch_frequency_periods}}

            ## 常用标签（时长）
            {{top_tags_table}}

            ## 标记区间
            {{marker_spans}}

            ## 用户备注
            {{notes}}
            """
        }
    }
}
