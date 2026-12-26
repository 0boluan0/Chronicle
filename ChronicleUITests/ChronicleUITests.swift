import AppKit
import Foundation
import SQLCipher
import XCTest

final class ChronicleUITests: XCTestCase {
    private struct Workspace {
        let root: URL
        let exportRoot: URL
        let appSupportRoot: URL
    }

    private enum OnboardingStepID: String {
        case value
        case privacy
        case ready
    }

    private enum OnboardingStepProgress {
        case current
        case viewed
        case upcoming
    }

    private enum OnboardingHealthFixture: String {
        case failed
        case attention
        case ready
    }

    private enum LaunchAtLoginFixture: String {
        case disabled
        case enabled
        case requiresApproval
    }

    private enum ProductionLikeRuntimeFixture: String {
        case automaticCaptureSuccess = "automatic-capture-success"
        case automaticCaptureWriteFailure = "automatic-capture-write-failure"
        case noEvents = "no-events"

        var requiresAnchor: Bool { self != .noEvents }
    }

    private var launchedApps: [XCUIApplication] = []
    private var workspaces: [Workspace] = []
    private var workspaceRoots: [URL] = []
    private var defaultsSuiteNames: Set<String> = []

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        for app in launchedApps.reversed() where app.state != .notRunning {
            app.terminate()
        }
        for workspace in workspaces {
            cleanupTargetDefaults(for: workspace)
        }
        for suiteName in defaultsSuiteNames {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        for root in workspaceRoots where FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
        launchedApps.removeAll()
        workspaces.removeAll()
        workspaceRoots.removeAll()
        defaultsSuiteNames.removeAll()
        try super.tearDownWithError()
    }

    func testEnglishPublicBetaSmoke() throws {
        try runPublicBetaSmoke(
            language: "en",
            appLanguageLabel: "App Language",
            finishLabel: "Continue Without Check",
            verifyLanguageSwitch: true
        )
    }

    func testChinesePublicBetaSmoke() throws {
        try runPublicBetaSmoke(
            language: "zh-Hans",
            appLanguageLabel: "应用语言",
            finishLabel: "跳过检查并继续",
            verifyLanguageSwitch: false
        )
    }

    func testTagsPreferencesClassificationSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settingsTags",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        let sections = app.radioGroups["tagsRules.sectionPicker"]
        XCTAssertTrue(sections.waitForExistence(timeout: 10))
        let categories = sections.radioButtons[surfaceLabel(english: "Categories", simplifiedChinese: "分类")]
        let rules = sections.radioButtons[surfaceLabel(english: "Rules", simplifiedChinese: "规则")]
        XCTAssertTrue(categories.waitForExistence(timeout: 5))
        XCTAssertTrue(rules.exists)
        XCTAssertTrue(sections.radioButtons[surfaceLabel(english: "Apps", simplifiedChinese: "应用")].exists)
        XCTAssertEqual(sections.radioButtons.count, 3)
        XCTAssertFalse(app.staticTexts["1. Categories"].exists)
        XCTAssertFalse(app.staticTexts["2. Apps"].exists)
        XCTAssertFalse(app.staticTexts["3. Automation"].exists)
        XCTAssertFalse(app.staticTexts["Recommended next"].exists)
        XCTAssertFalse(app.staticTexts["Use the app list as a release check."].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tags.setup.header"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tags.setup.actions"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tags.setup.nextStep"].exists)
        XCTAssertFalse(app.buttons["tags.setup.nextAction"].exists)
        XCTAssertFalse(app.buttons["tags.setup.primaryAction"].exists)
        XCTAssertFalse(app.buttons["tags.setup.reviewApps"].exists)
        XCTAssertFalse(app.buttons["tags.setup.reviewAutomation"].exists)
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Your categories", simplifiedChinese: "分类概况")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "All starter categories are in place", simplifiedChinese: "已添加全部预设分类")].waitForExistence(timeout: 5))
        recordWindow(app, "17-categories")
        XCTAssertFalse(app.descendants(matching: .any)["tagsRules.headerPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tagsRules.headerPath.tags"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tagsRules.headerPath.rules"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tags.empty.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tagsRules.outcomeStrip"].exists)
        XCTAssertFalse(app.staticTexts["Categories shape the daily log."].exists)
        XCTAssertFalse(app.staticTexts["Log structure"].exists)

        let preferencesScroll = app.scrollViews["preferences.page.scroll"]
        XCTAssertTrue(preferencesScroll.waitForExistence(timeout: 5))
        clickElement(rules, in: app)
        XCTAssertTrue(app.textFields["rules.create.name"].waitForExistence(timeout: 5))
        recordWindow(app, "27-rules")
        clickElement(categories, in: app)
        let categoryDraft = app.textFields["tags.create.name"]
        XCTAssertTrue(scroll(preferencesScroll, to: categoryDraft))
        replaceText("Unsaved category", in: categoryDraft, app: app)
        XCTAssertTrue(scroll(preferencesScroll, to: rules, attempts: 10, deltaY: 210))
        clickElement(rules, in: app)
        let keepCategory = app.buttons["preferences.tags.navigation.keepEditing"]
        XCTAssertTrue(keepCategory.waitForExistence(timeout: 5))
        clickElement(keepCategory, in: app)
        XCTAssertEqual(categoryDraft.value as? String, "Unsaved category")
        XCTAssertFalse(app.textFields["rules.create.name"].exists)
        let supportSection = app.descendants(matching: .any)["preferences.section.support"]
        XCTAssertTrue(supportSection.waitForExistence(timeout: 5))
        clickElement(supportSection, in: app)
        let keepEditing = app.buttons["preferences.navigation.keepEditing"]
        XCTAssertTrue(
            keepEditing.waitForExistence(timeout: 5),
            "Leaving Settings must not silently discard a category draft."
        )
        clickElement(keepEditing, in: app)
        XCTAssertTrue(categoryDraft.waitForExistence(timeout: 5))
        XCTAssertEqual(categoryDraft.value as? String, "Unsaved category")

        app.terminate()
    }

    func testTagWizardReviewSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "tagWizard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Frequently used apps", simplifiedChinese: "常用应用")].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "No unsaved changes", simplifiedChinese: "没有未保存的修改")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["wizard.controls"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["wizard.rangeDetail"].waitForExistence(timeout: 5))
        recordWindow(app, "28-apps")
        XCTAssertFalse(app.descendants(matching: .any)["wizard.outcomeStrip"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.outcome.item.review"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.outcome.item.sections"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.outcome.item.future"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.emptyPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.emptyPath.capture"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.emptyPath.sections"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.emptyPath.refresh"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.loadingPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.loadingPath.activity"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.loadingPath.tags"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.loadingPath.queue"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["wizard.row.applyError"].exists)

        app.terminate()
    }

    func testAppMappingsReviewWorkspaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "tagWizard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "App defaults", simplifiedChinese: "应用的默认分类")].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "No apps awaiting a category", simplifiedChinese: "当前没有待分类的应用")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "App list", simplifiedChinese: "应用列表")].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.impactStrip"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.impact.future"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.impact.today"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.impact.rules"].exists)
        XCTAssertTrue(app.buttons["appMappings.filterAll"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["appMappings.filterWorkspace"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.filterGuide"].exists)
        XCTAssertTrue(app.buttons["appMappings.refresh"].waitForExistence(timeout: 5))
        let mappingSearch = app.textFields["appMappings.search"]
        XCTAssertTrue(mappingSearch.waitForExistence(timeout: 5))
        replaceText("Safari", in: mappingSearch, app: app)
        XCTAssertTrue(app.buttons["appMappings.clearSearchInput"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["appMappings.activeFilters"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Active filters", simplifiedChinese: "当前筛选")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Search: Safari", simplifiedChinese: "搜索：Safari")].waitForExistence(timeout: 5))
        let clearFilters = app.buttons["appMappings.clearFilters"]
        XCTAssertTrue(clearFilters.waitForExistence(timeout: 5))
        let appList = app.scrollViews["preferences.page.scroll"]
        let result = app.staticTexts["Safari"]
        XCTAssertTrue(scroll(appList, to: result, attempts: 10, deltaY: -180))
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(revealControl(clearFilters, in: appList))
        recordWindow(app, "45-app-filter")
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyState"].exists)
        clickElement(clearFilters, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !app.buttons["appMappings.clearSearchInput"].exists })
        XCTAssertTrue(waitUntil(timeout: 5) { !app.descendants(matching: .any)["appMappings.activeFilters"].exists })
        XCTAssertTrue(app.descendants(matching: .any)["appMappings.list.header"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["appMappings.row.header"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyState"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyPath.capture"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyPath.today"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["appMappings.emptyPath.review"].exists)
        XCTAssertFalse(app.buttons["appMappings.emptyCheckCapture"].exists)
        XCTAssertFalse(app.buttons["appMappings.emptyResumeCapture"].exists)

        app.terminate()
    }

    func testQuickMarkerPanelGuidanceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "quickMarker",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            quickMarkerUsesMinimumSize: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["quickMarker.workspace"].waitForExistence(timeout: 10))
        let quickMarkerField = app.textFields["quickMarker.text"]
        XCTAssertTrue(waitUntil(timeout: 5) {
            quickMarkerField.exists && quickMarkerField.isHittable
        }, "The compact Quick Capture window must open with its composer visible.")
        XCTAssertTrue(app.buttons["quickMarker.headerClose"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["quickMarker.contextSection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["quickMarker.routeSection"].waitForExistence(timeout: 5))
        let modeControl = app.radioGroups["quickMarker.mode"]
        XCTAssertTrue(modeControl.waitForExistence(timeout: 5))
        XCTAssertEqual(
            modeControl.label,
            surfaceLabel(english: "Entry type", simplifiedChinese: "记录类型")
        )
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Note starters", simplifiedChinese: "常用开头")].waitForExistence(timeout: 5))
        recordWindow(app, "12-note-capture")
        XCTAssertFalse(app.buttons["quickMarker.close"].exists)
        for template in ["decision", "takeaway", "question", "blocked", "handoff", "followUp"] {
            XCTAssertTrue(app.buttons["quickMarker.starter.\(template)"].exists, template)
        }
        XCTAssertTrue(app.buttons["quickMarker.headerClose"].isHittable)
        let quickMarkerScroll = app.scrollViews["quickMarker.scroll"]
        XCTAssertTrue(quickMarkerScroll.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(
            quickMarkerScroll,
            to: app.buttons["quickMarker.starter.blocked"],
            deltaY: -160
        ))
        XCTAssertTrue(app.buttons["quickMarker.starter.question"].exists)
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "No recent entries", simplifiedChinese: "暂时没有记录")].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.recentEmpty.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.headerProgress"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.headerStatus"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.composerModeStatus"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.outcome"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["quickMarker.reviewLoop"].exists)
        XCTAssertFalse(app.staticTexts["Next steps"].exists)
        XCTAssertFalse(app.staticTexts["Pick starter"].exists)
        XCTAssertFalse(app.staticTexts["Reuse next"].exists)

        quickMarkerScroll.scroll(byDeltaX: 0, deltaY: 4_000)
        let decisionStarter = app.buttons["quickMarker.starter.decision"]
        XCTAssertTrue(waitUntil(timeout: 5) { decisionStarter.isHittable })
        clickElement(decisionStarter, in: app)
        let quickMarkerTextField = quickMarkerField
        XCTAssertTrue(quickMarkerTextField.waitForExistence(timeout: 5))
        XCTAssertTrue(
            String(describing: quickMarkerTextField.value ?? "").contains(
                surfaceLabel(english: "Decision:", simplifiedChinese: "决策：")
            )
        )
        clickElement(quickMarkerTextField, in: app)
        ensureForeground(app)
        app.typeKey(.rightArrow, modifierFlags: .command)
        enterFocusedText("ship fix", app: app)
        let expectedDecisionText = surfaceLabel(
            english: "Decision: ship fix",
            simplifiedChinese: "决策：ship fix"
        )
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                String(describing: quickMarkerTextField.value ?? "") == expectedDecisionText
            }
        )
        recordWindow(app, "25-writing")

        // Walk both directions with a real draft at the minimum window width.
        let sessionMode = modeControl.radioButtons[surfaceLabel(english: "Focus session", simplifiedChinese: "专注时段")]
        let noteMode = modeControl.radioButtons[surfaceLabel(english: "Note", simplifiedChinese: "笔记")]
        XCTAssertTrue(sessionMode.isHittable, "The mode picker must stay reachable above the scrolling editor.")
        clickElement(sessionMode, in: app)
        let intervalControls = app.radioGroups["quickMarker.intervalAction"]
        XCTAssertTrue(intervalControls.waitForExistence(timeout: 5))
        XCTAssertTrue(intervalControls.radioButtons.firstMatch.isHittable)
        XCTAssertEqual(quickMarkerTextField.value as? String, expectedDecisionText)
        let sessionIdeas = app.staticTexts[surfaceLabel(english: "Session name ideas", simplifiedChinese: "任务名称示例")]
        XCTAssertTrue(sessionIdeas.waitForExistence(timeout: 5))
        recordWindow(app, "54-compact-focus")
        XCTAssertTrue(noteMode.isHittable)
        clickElement(noteMode, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !intervalControls.exists && !sessionIdeas.exists })
        XCTAssertEqual(quickMarkerTextField.value as? String, expectedDecisionText)

        clickElement(app.buttons["quickMarker.starter.takeaway"], in: app)
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                String(describing: quickMarkerTextField.value ?? "").contains(
                    surfaceLabel(english: "Takeaway: ship fix", simplifiedChinese: "要点：ship fix")
                )
            }
        )
        let relabeledStarterText = String(describing: quickMarkerTextField.value ?? "")
        XCTAssertTrue(relabeledStarterText.contains(surfaceLabel(english: "Takeaway: ship fix", simplifiedChinese: "要点：ship fix")))
        XCTAssertFalse(relabeledStarterText.contains(surfaceLabel(english: "Decision: ship fix", simplifiedChinese: "决策：ship fix")))

        let submit = app.buttons["quickMarker.submit"]
        XCTAssertTrue(waitUntil(timeout: 5) { submit.exists && submit.isEnabled })
        clickElement(submit, in: app)

        let status = app.descendants(matching: .any)["quickMarker.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        let statusMessage = app.descendants(matching: .any)["quickMarker.status.message"]
        XCTAssertTrue(statusMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(statusMessage.isHittable, "Capture feedback must remain visible at the minimum window size.")
        let savedTitle = surfaceLabel(english: "Saved", simplifiedChinese: "已记录")
        XCTAssertEqual(
            statusMessage.label.components(separatedBy: savedTitle).count - 1,
            1,
            "The capture outcome title must be announced exactly once."
        )
        recordWindow(app, "32-saved-note")
        let openNotes = app.buttons["quickMarker.openNotes"]
        XCTAssertTrue(openNotes.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["quickMarker.setLogFolder"].waitForExistence(timeout: 5))

        clickElement(openNotes, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["timeline.workBlocks.page"].exists)
        XCTAssertTrue(app.staticTexts[relabeledStarterText].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "notes.dayHeading").count, 1)
        recordWindow(app, "33-note-in-library")

        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        // The saved point note is the only item in this archive. The popover
        // must not call this queue empty or present the note as tracked time.
        let menu = makeApp(route: "popover", language: surfaceLanguage, workspace: workspace, resetState: false)
        menu.launch()
        let pending = menu.buttons["popover.openPendingReview"]
        XCTAssertTrue(pending.waitForExistence(timeout: 10))
        XCTAssertTrue(pending.isHittable)
        let count = menu.descendants(matching: .any)["popover.pendingReview.count"]
        XCTAssertEqual(String(describing: count.value ?? ""),
                       surfaceLabel(english: "Pending notes, 1", simplifiedChinese: "1 条笔记待复盘"))
        recordWindow(menu, "55-notes-only")
        clickElement(pending, in: menu)
        XCTAssertTrue(menu.descendants(matching: .any)["pendingReview.notes"].waitForExistence(timeout: 10))
        XCTAssertTrue(menu.staticTexts[relabeledStarterText].waitForExistence(timeout: 5))
        XCTAssertFalse(menu.descendants(matching: .any)["pendingReview.sessionFigures"].exists)
        XCTAssertFalse(menu.buttons["pendingReview.mergeSelected"].exists)
        let notesCount = menu.descendants(matching: .any)["pendingReview.notes.count"]
        XCTAssertTrue(accessibilityText(notesCount).contains(surfaceLabel(english: "1 note", simplifiedChinese: "1 条笔记")))
        recordWindow(menu, "56-note-review")
        menu.terminate()
    }

    func testPopoverControllerSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        var app = makeApp(
            route: "popover",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            idleSuppression: "media",
            quickMarkerUsesMinimumSize: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["popover.controller"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["popover.time"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.tracking"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.currentApp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.todaySummary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["popover.todaySummary.openTimeline"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.dailyLog"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["popover.dailyLog.action"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.pendingReview"].waitForExistence(timeout: 5))
        let pendingReviewCount = app.descendants(matching: .any)["popover.pendingReview.count"]
        XCTAssertTrue(pendingReviewCount.waitForExistence(timeout: 5))
        let openPendingReview = app.buttons["popover.openPendingReview"]
        let quickNote = app.buttons["popover.quickNote"]
        let manualWork = app.buttons["popover.manualWork"]
        XCTAssertEqual(
            String(describing: pendingReviewCount.value ?? ""),
            surfaceLabel(english: "Pending review, 0", simplifiedChinese: "0 段待复盘")
        )
        XCTAssertFalse(openPendingReview.exists, "An empty review queue must not present a dead-end primary action.")
        XCTAssertTrue(quickNote.waitForExistence(timeout: 5))
        XCTAssertTrue(manualWork.waitForExistence(timeout: 5))
        recordWindow(app, "10-menu")
        XCTAssertTrue(quickNote.isHittable, "Quick Note must remain on the standard popover first screen")
        XCTAssertTrue(manualWork.isHittable, "Manual Work must remain on the standard popover first screen")
        let expectedZeroDuration = surfaceLabel(english: "0m", simplifiedChinese: "0 分")
        let activeDuration = app.descendants(matching: .any)["popover.todaySummary.active"]
        let idleDuration = app.descendants(matching: .any)["popover.todaySummary.idle"]
        XCTAssertTrue(activeDuration.waitForExistence(timeout: 5))
        XCTAssertTrue(idleDuration.waitForExistence(timeout: 5))
        for (metric, title) in [
            (activeDuration, surfaceLabel(english: "Active", simplifiedChinese: "活跃")),
            (idleDuration, surfaceLabel(english: "Idle", simplifiedChinese: "空闲"))
        ] {
            let description = accessibilityText(metric)
            XCTAssertTrue(description.contains(title), description)
            XCTAssertTrue(description.contains(expectedZeroDuration), description)
        }

        clickElement(quickNote, in: app)
        let controllerQuickMarkerField = app.textFields["quickMarker.text"]
        XCTAssertTrue(controllerQuickMarkerField.waitForExistence(timeout: 5))
        XCTAssertTrue(controllerQuickMarkerField.isHittable)
        XCTAssertTrue(waitUntil(timeout: 5) { hasKeyboardFocus(controllerQuickMarkerField) })
        let floating = app.windows.containing(.textField, identifier: "quickMarker.text").firstMatch
        if floating.exists {
            let image = XCTAttachment(screenshot: floating.screenshot())
            image.name = "Chronicle-59-floating-\(surfaceLanguage)"
            image.lifetime = .keepAlways
            add(image)
        }
        enterFocusedText("First focus probe", app: app)
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                String(describing: controllerQuickMarkerField.value ?? "") == "First focus probe"
            },
            "The production Quick Capture panel must autofocus without an extra click."
        )
        clickElement(app.buttons["quickMarker.clearText"], in: app)
        let controllerQuickMarkerScroll = app.descendants(matching: .any)["quickMarker.scroll"]
        XCTAssertTrue(controllerQuickMarkerScroll.waitForExistence(timeout: 5))
        for deltaY in [CGFloat(800), CGFloat(800), CGFloat(800), CGFloat(-800), CGFloat(-800), CGFloat(-800)]
        where controllerQuickMarkerField.isHittable {
            controllerQuickMarkerScroll.scroll(byDeltaX: 0, deltaY: deltaY)
        }
        XCTAssertFalse(
            controllerQuickMarkerField.isHittable,
            "The reopen regression must begin from a deliberately scrolled-away composer."
        )
        let modePicker = app.radioGroups["quickMarker.mode"]
        XCTAssertTrue(modePicker.radioButtons.element(boundBy: 1).isHittable,
                      "Scrolling past the composer must leave the mode picker in place.")
        clickElement(app.buttons["quickMarker.headerClose"], in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !controllerQuickMarkerField.exists })

        clickElement(quickNote, in: app)
        XCTAssertTrue(controllerQuickMarkerField.waitForExistence(timeout: 5))
        XCTAssertTrue(controllerQuickMarkerField.isHittable)
        XCTAssertTrue(waitUntil(timeout: 5) { hasKeyboardFocus(controllerQuickMarkerField) })
        enterFocusedText("Reopen focus probe", app: app)
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                String(describing: controllerQuickMarkerField.value ?? "") == "Reopen focus probe"
            },
            "Reopening the production Quick Capture panel must restore keyboard focus."
        )
        clickElement(app.buttons["quickMarker.clearText"], in: app)
        clickElement(app.buttons["quickMarker.headerClose"], in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !controllerQuickMarkerField.exists })

        clickElement(manualWork, in: app)
        let popoverManualTitle = app.textFields["manualBlock.title"]
        XCTAssertTrue(popoverManualTitle.waitForExistence(timeout: 5))
        let popoverManualHeading = app.descendants(matching: .any)["manualBlock.heading"]
        XCTAssertTrue(popoverManualHeading.waitForExistence(timeout: 5))
        XCTAssertEqual(
            displayedText(popoverManualHeading),
            surfaceLabel(
                english: "Add work away from your Mac",
                simplifiedChinese: "补记离开 Mac 时的工作"
            )
        )
        XCTAssertEqual(
            app.buttons["manualBlock.cancel"].label,
            surfaceLabel(english: "Cancel", simplifiedChinese: "取消")
        )
        replaceText("Popover pending review smoke", in: popoverManualTitle, app: app)
        let popoverManualSave = app.buttons["manualBlock.save"]
        XCTAssertTrue(waitUntil(timeout: 5) { popoverManualSave.exists && popoverManualSave.isEnabled })
        clickElement(popoverManualSave, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.status"].waitForExistence(timeout: 10))
        app.terminate()
        XCTAssertTrue(waitUntil(timeout: 5) { app.state == .notRunning })

        // A nonempty day exercises the chained summary → previous day →
        // top tag → top app queries. An empty archive takes a shorter path.
        let midnight = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        try executeFixtureSQL("""
            INSERT INTO Activities(start_time, end_time, app_name, bundle_id, window_title, is_idle)
            VALUES (\(midnight), \(midnight + 600), 'Reader', 'com.example.reader', 'ST447 Lecture', 0);
            """, in: workspace.appSupportRoot.appendingPathComponent("activity.sqlite"))

        app = makeApp(
            route: "popover",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: false,
            idleSuppression: "media"
        )
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["popover.controller"].waitForExistence(timeout: 10))
        let topContext = app.descendants(matching: .any)["popover.todaySummary.topContext"]
        XCTAssertTrue(topContext.waitForExistence(timeout: 10))
        XCTAssertTrue(accessibilityText(topContext).contains("Reader"), accessibilityText(topContext))
        let expectedStudy = surfaceLabel(english: "10m", simplifiedChinese: "10 分")
        let studyToday = app.buttons["popover.time"]
        XCTAssertTrue(waitUntil(timeout: 5) { studyToday.label.contains(expectedStudy) }, studyToday.label)
        let populatedOpenPendingReview = app.buttons["popover.openPendingReview"]
        XCTAssertTrue(populatedOpenPendingReview.waitForExistence(timeout: 5))
        XCTAssertTrue(populatedOpenPendingReview.isHittable, "Pending Review must be prominent when work is waiting.")
        XCTAssertTrue(app.buttons["popover.quickNote"].isHittable)
        XCTAssertTrue(app.buttons["popover.manualWork"].isHittable)
        let logAction = app.buttons["popover.dailyLog.action"]
        XCTAssertTrue(logAction.waitForExistence(timeout: 5))
        let menu = app.scrollViews["popover.controller"]
        XCTAssertTrue(menu.frame.contains(logAction.frame),
                      "Daily log should fit beside the review and media explanation at the standard size.")
        recordWindow(app, "11-menu-in-use")

        XCTAssertTrue(app.buttons["popover.toggleTracking"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["popover.openSettings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["popover.idleSuppression"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["popover.idleSuppression.reason.mediaPlaying"]
                .waitForExistence(timeout: 5)
        )
        let reviewIdleSettings = app.buttons["popover.idleSuppression.review"]
        XCTAssertTrue(reviewIdleSettings.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(app.scrollViews["popover.controller"], to: reviewIdleSettings, deltaY: -160))
        XCTAssertEqual(
            reviewIdleSettings.label,
            surfaceLabel(english: "Idle Settings", simplifiedChinese: "空闲设置")
        )
        clickElement(reviewIdleSettings, in: app)
        let liveDecision = app.descendants(matching: .any)["preferences.advancedTracking.idleLiveStatus"]
        XCTAssertTrue(liveDecision.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.scrollViews["preferences.page.scroll"].frame.intersects(liveDecision.frame)
        }, "The menu bar explanation should lead directly to the current idle decision.")
        recordWindow(app, "42-idle")
        XCTAssertFalse(app.descendants(matching: .any)["popover.commandCenter"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.positioning"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.commandCenter.flow"].exists)
        XCTAssertFalse(app.staticTexts["Next Step"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.headerProgress"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.commandCenter.progress"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.emptyPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.emptyPath.capture"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.emptyPath.context"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.emptyPath.closeout"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.guidance.openFolder"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.guidance.exportDaily"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.guidance.addNote"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.dailySnapshot.guidance.reviewTimeline"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.captureHealth"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["popover.privacyGuardrail"].exists)
        app.terminate()

        let captureFailureWorkspace = try makeWorkspace(language: surfaceLanguage)
        app = makeApp(
            route: "popover",
            language: surfaceLanguage,
            workspace: captureFailureWorkspace,
            resetState: true,
            productionLikeRuntimeFixture: .automaticCaptureWriteFailure,
            runtimeAnchorEpoch: Int64(Date().timeIntervalSince1970) - 180
        )
        app.launch()

        let captureFailure = app.buttons["popover.captureSaveFailure"]
        XCTAssertTrue(captureFailure.waitForExistence(timeout: 10))
        XCTAssertEqual(
            captureFailure.label,
            surfaceLabel(
                english: "Some activity was not saved. Open App Health",
                simplifiedChinese: "部分活动未能保存。打开运行状况"
            )
        )
        XCTAssertFalse(
            captureFailure.label.contains(
                surfaceLabel(english: "Recording", simplifiedChinese: "记录中")
            ),
            "A failed capture write must never retain the green recording claim."
        )
        let failureDatabase = captureFailureWorkspace.appSupportRoot.appendingPathComponent("activity.sqlite")
        XCTAssertEqual(sqliteInteger(
            database: failureDatabase,
            query: "SELECT COUNT(*) FROM RawEvents WHERE bundle_id = 'com.chronicle.ui-fixture.editor';"
        ), 0)
        let openCaptureHealth = app.buttons["popover.captureHealth"]
        XCTAssertTrue(openCaptureHealth.waitForExistence(timeout: 5))
        let failureDetail = app.staticTexts["popover.captureSaveFailure.detail"]
        XCTAssertTrue(failureDetail.waitForExistence(timeout: 5))
        XCTAssertEqual(displayedText(failureDetail), surfaceLabel(
            english: "Your timeline may have gaps since Chronicle opened.",
            simplifiedChinese: "本次打开 Chronicle 后，时间线里可能缺少记录。"
        ))
        XCTAssertTrue(openCaptureHealth.isHittable)
        recordWindow(app, "50-save-failure")
        clickElement(openCaptureHealth, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["selfCheck.page"].waitForExistence(timeout: 10))
        app.terminate()
    }

    func testArchiveStartupFailureRecoverySurfaceSmoke() throws {
        // REC-001 production-like pre-Defaults recovery journey. This launch executes the real
        // archive preparation failure path before AppState or defaults-backed UI may exist.
        let recoveryWorkspace = try makeWorkspace(language: surfaceLanguage)
        let diagnosticsURL = recoveryWorkspace.exportRoot
            .appendingPathComponent("rec-001-startup-diagnostics.json", isDirectory: false)
        let invalidPortableArchiveURL = recoveryWorkspace.root
            .appendingPathComponent("rec-001-invalid-source.chroniclearchive", isDirectory: false)
        let privateSentinel = "REC001_PRIVATE_SENTINEL_\(UUID().uuidString)"
        try Data(String(repeating: privateSentinel, count: 4).utf8).write(
            to: invalidPortableArchiveURL,
            options: .atomic
        )

        let recoveryApp = makeApp(
            route: nil,
            language: surfaceLanguage,
            workspace: recoveryWorkspace,
            resetState: true,
            productionLikeRuntimeFixture: .noEvents,
            preDefaultsStartupFailure: true,
            preDefaultsDiagnosticsURL: diagnosticsURL,
            preDefaultsPortableArchiveURL: invalidPortableArchiveURL,
            clearDefaultsOnTerminate: false
        )
        recoveryApp.launch()

        let recoveryRoot = recoveryApp.descendants(matching: .any)["startupRecovery.root"]
        XCTAssertTrue(recoveryRoot.waitForExistence(timeout: 15))
        let recoveryActions = [
            (
                identifier: "startupRecovery.retry",
                english: "Retry",
                simplifiedChinese: "重试"
            ),
            (
                identifier: "startupRecovery.exportDiagnostics",
                english: "Export Startup Diagnostics…",
                simplifiedChinese: "导出启动诊断…"
            ),
            (
                identifier: "startupRecovery.restorePortableArchive",
                english: "Restore from Portable Archive…",
                simplifiedChinese: "从便携式档案恢复…"
            ),
            (
                identifier: "startupRecovery.quit",
                english: "Quit",
                simplifiedChinese: "退出"
            )
        ]
        for action in recoveryActions {
            let button = recoveryApp.buttons[action.identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing \(action.identifier).")
            XCTAssertEqual(
                button.label,
                surfaceLabel(
                    english: action.english,
                    simplifiedChinese: action.simplifiedChinese
                )
            )
        }
        XCTAssertTrue(recoveryApp.buttons["startupRecovery.restorePortableArchive"].isEnabled)

        let privacyNote = recoveryApp.descendants(matching: .any)[
            "startupRecovery.diagnosticsPrivacy"
        ]
        XCTAssertTrue(privacyNote.waitForExistence(timeout: 5))
        XCTAssertTrue(
            accessibilityText(privacyNote).contains(
                surfaceLabel(
                    english: "Startup diagnostics contain only the generation time, app version/build/identifier, macOS version, sandbox status, safe failure stage, attempt count, and available recovery options. They contain no filesystem paths, usernames, keys, archive content, observed app names, or window titles.",
                    simplifiedChinese: "启动诊断仅包含生成时间、应用版本/构建/标识、macOS 版本、沙盒状态、安全失败阶段、尝试次数和可用恢复选项；不会包含文件路径、用户名、密钥、档案内容、采集到的应用名称或窗口标题。"
                )
            )
        )

        for forbiddenSurface in [
            "popover.controller",
            "popover.archiveUnavailable",
            "dashboard.sidebar.header",
            "dashboard.archiveUnavailable",
            "onboarding.header",
            "onboarding.page.value"
        ] {
            XCTAssertFalse(
                recoveryApp.descendants(matching: .any)[forbiddenSurface].exists,
                "Pre-Defaults recovery must not instantiate \(forbiddenSurface)."
            )
        }

        // REC-001 direct diagnostics action: no save panel, but the production encoder/writer run.
        clickElement(recoveryApp.buttons["startupRecovery.exportDiagnostics"], in: recoveryApp)
        let recoveryStatus = recoveryApp.descendants(matching: .any)["startupRecovery.status"]
        let exportSucceeded = waitUntil(timeout: 15) {
            recoveryStatus.exists
                && self.displayedText(recoveryStatus) == self.surfaceLabel(
                    english: "Startup diagnostics were exported safely.",
                    simplifiedChinese: "启动诊断已安全导出。"
                )
                && FileManager.default.fileExists(atPath: diagnosticsURL.path)
        }
        XCTAssertTrue(exportSucceeded, "Startup diagnostics did not finish safely.")

        let diagnosticsData = try Data(contentsOf: diagnosticsURL)
        let diagnostics = try XCTUnwrap(
            JSONSerialization.jsonObject(with: diagnosticsData) as? [String: Any]
        )
        XCTAssertEqual(Set(diagnostics.keys), Set(["schemaVersion", "metadata", "context"]))
        XCTAssertEqual(diagnostics["schemaVersion"] as? Int, 1)
        let metadata = try XCTUnwrap(diagnostics["metadata"] as? [String: Any])
        XCTAssertEqual(
            Set(metadata.keys),
            Set([
                "generatedAt",
                "appVersion",
                "appBuild",
                "bundleIdentifier",
                "operatingSystem",
                "sandboxed"
            ])
        )
        let operatingSystem = try XCTUnwrap(metadata["operatingSystem"] as? [String: Any])
        XCTAssertEqual(
            Set(operatingSystem.keys),
            Set(["majorVersion", "minorVersion", "patchVersion"])
        )
        let context = try XCTUnwrap(diagnostics["context"] as? [String: Any])
        XCTAssertEqual(
            Set(context.keys),
            Set(["stageCode", "attempt", "portableRecoveryOffered"])
        )
        XCTAssertEqual(context["stageCode"] as? String, "archive_preparation_failed")
        XCTAssertEqual(context["attempt"] as? Int, 1)
        XCTAssertEqual(context["portableRecoveryOffered"] as? Bool, true)
        let diagnosticsText = String(decoding: diagnosticsData, as: UTF8.self)
        for forbiddenValue in [
            recoveryWorkspace.root.path,
            recoveryWorkspace.root.lastPathComponent,
            invalidPortableArchiveURL.path,
            privateSentinel
        ] {
            XCTAssertFalse(
                diagnosticsText.contains(forbiddenValue),
                "Startup diagnostics leaked a workspace-bound private value."
            )
        }

        // REC-001 direct restore action: select a real ordinary invalid file, then inspect it.
        clickElement(
            recoveryApp.buttons["startupRecovery.restorePortableArchive"],
            in: recoveryApp
        )
        let passphrase = recoveryApp.secureTextFields["startupRecovery.passphrase"]
        XCTAssertTrue(passphrase.waitForExistence(timeout: 5))
        clickElement(passphrase, in: recoveryApp)
        enterFocusedText("correct horse battery staple", app: recoveryApp)
        let inspectArchive = recoveryApp.buttons["startupRecovery.inspectPortableArchive"]
        XCTAssertTrue(waitUntil(timeout: 5) { inspectArchive.exists && inspectArchive.isEnabled })
        clickElement(inspectArchive, in: recoveryApp)
        let inspectionFailed = waitUntil(timeout: 15) {
            recoveryStatus.exists
                && self.displayedText(recoveryStatus) == self.surfaceLabel(
                    english: "The selected portable archive could not be verified. Nothing was installed.",
                    simplifiedChinese: "无法验证所选便携式档案。文件未被安装。"
                )
        }
        XCTAssertTrue(inspectionFailed, "Invalid portable archive did not fail safely.")
        XCTAssertFalse(accessibilityText(recoveryStatus).contains(privateSentinel))
        XCTAssertFalse(accessibilityText(recoveryStatus).contains(recoveryWorkspace.root.path))

        clickElement(recoveryApp.buttons["startupRecovery.cancelRestore"], in: recoveryApp)
        let retryButton = recoveryApp.buttons["startupRecovery.retry"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 5))
        clickElement(retryButton, in: recoveryApp)
        let retryRemainedBlocked = waitUntil(timeout: 15) {
            recoveryRoot.exists
                && recoveryStatus.exists
                && self.displayedText(recoveryStatus) == self.surfaceLabel(
                    english: "The archive still could not start safely. You can retry again or choose another recovery option.",
                    simplifiedChinese: "档案仍无法安全启动。你可以再次重试或选择其他恢复方式。"
                )
        }
        XCTAssertTrue(retryRemainedBlocked, "Injected retry unexpectedly crossed the startup gate.")
        XCTAssertFalse(recoveryApp.descendants(matching: .any)["popover.controller"].exists)
        XCTAssertFalse(recoveryApp.descendants(matching: .any)["dashboard.sidebar.header"].exists)
        XCTAssertFalse(recoveryApp.descendants(matching: .any)["onboarding.header"].exists)

        let quitButton = recoveryApp.buttons["startupRecovery.quit"]
        XCTAssertTrue(quitButton.waitForExistence(timeout: 5))
        clickElement(quitButton, in: recoveryApp)
        XCTAssertTrue(
            waitUntil(timeout: 10) { recoveryApp.state == .notRunning },
            "Startup recovery Quit did not terminate Chronicle."
        )

        // Preserve the established post-Defaults three-surface archive-unavailable coverage.
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "popover",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            useSystemPanels: true,
            archiveStartupFailure: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["popover.archiveUnavailable"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["popover.retryArchive"].waitForExistence(timeout: 5))
        recordWindow(app, "51-archive-unavailable")
        let popoverRestore = app.buttons["popover.restorePortableArchive"]
        XCTAssertTrue(popoverRestore.waitForExistence(timeout: 5))
        XCTAssertEqual(
            popoverRestore.label,
            surfaceLabel(
                english: "Restore from Portable Archive…",
                simplifiedChinese: "从便携式档案恢复…"
            )
        )
        XCTAssertEqual(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "UI_TEST_MIGRATION_SENTINEL")).count,
            0
        )
        let quickNote = app.buttons["popover.quickNote"]
        XCTAssertTrue(quickNote.waitForExistence(timeout: 5))
        XCTAssertFalse(quickNote.isEnabled)
        assertPortableArchiveRecoveryRoute(in: app, entry: popoverRestore)

        app.terminate()

        let dashboardWorkspace = try makeWorkspace(language: surfaceLanguage)
        let dashboardApp = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: dashboardWorkspace,
            resetState: true,
            useSystemPanels: true,
            archiveStartupFailure: true
        )
        dashboardApp.launch()

        XCTAssertTrue(
            dashboardApp.descendants(matching: .any)["dashboard.archiveUnavailable"]
                .waitForExistence(timeout: 10)
        )
        XCTAssertTrue(dashboardApp.buttons["dashboard.retryArchive"].waitForExistence(timeout: 5))
        for pageIdentifier in [
            "pendingReview.page",
            "timeline.workBlocks.page",
            "notes.page",
            "insights.workBlocks.page",
            "integrations.page"
        ] {
            XCTAssertFalse(
                dashboardApp.descendants(matching: .any)[pageIdentifier].exists,
                "Archive recovery must not instantiate data page \(pageIdentifier)."
            )
        }
        for identifier in ["dashboard.toolbar.quickCapture", "dashboard.toolbar.manualWork",
                           "dashboard.section.pendingReview", "dashboard.section.notes",
                           "dashboard.section.timeline", "dashboard.section.time"] {
            let destination = dashboardApp.buttons[identifier]
            XCTAssertTrue(destination.waitForExistence(timeout: 4), identifier)
            XCTAssertFalse(destination.isEnabled, identifier)
        }
        XCTAssertTrue(dashboardApp.buttons["dashboard.openPreferences"].isEnabled)
        assertPortableArchiveRecoveryRoute(
            in: dashboardApp,
            entry: dashboardApp.buttons["dashboard.restorePortableArchive"]
        )

        dashboardApp.terminate()

        let onboardingWorkspace = try makeWorkspace(language: surfaceLanguage)
        let onboardingApp = makeApp(
            route: "welcome",
            language: surfaceLanguage,
            workspace: onboardingWorkspace,
            resetState: true,
            useSystemPanels: true,
            archiveStartupFailure: true
        )
        onboardingApp.launch()

        let recommendedDefaults = onboardingApp.buttons["onboarding.skipSetup"]
        XCTAssertTrue(recommendedDefaults.waitForExistence(timeout: 10))
        clickElement(recommendedDefaults, in: onboardingApp)

        XCTAssertTrue(onboardingApp.descendants(matching: .any)["onboarding.ready.health"].waitForExistence(timeout: 5))
        XCTAssertTrue(onboardingApp.buttons["onboarding.ready.health.retryArchive"].waitForExistence(timeout: 5))
        XCTAssertTrue(onboardingApp.buttons["onboarding.ready.health.details"].waitForExistence(timeout: 5))
        XCTAssertTrue(onboardingApp.buttons["onboarding.ready.openRecovery"].waitForExistence(timeout: 5))
        XCTAssertFalse(onboardingApp.buttons["onboarding.finish"].exists)
        XCTAssertTrue(
            onboardingApp.descendants(matching: .any)["onboarding.header"].label.contains(
                surfaceLabel(english: "Restore your archive first", simplifiedChinese: "需要先恢复档案")
            )
        )
        XCTAssertEqual(
            onboardingApp.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "UI_TEST_MIGRATION_SENTINEL")).count,
            0
        )
        assertPortableArchiveRecoveryRoute(
            in: onboardingApp,
            entry: onboardingApp.buttons["onboarding.ready.openRecovery"]
        )

        onboardingApp.terminate()
    }

    func testArchiveRecoveryNoticeOpensAppHealthAndDoesNotRepeatAfterAcknowledgement() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let firstLaunch = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            archiveRecoveryNotice: true,
            clearDefaultsOnTerminate: false
        )
        firstLaunch.launch()

        XCTAssertTrue(
            firstLaunch.descendants(matching: .any)["archive.recoveryNotice"]
                .waitForExistence(timeout: 10)
        )
        XCTAssertTrue(
            firstLaunch.staticTexts[
                surfaceLabel(
                    english: "Previous history restored",
                    simplifiedChinese: "已恢复之前可用的历史"
                )
            ].waitForExistence(timeout: 5)
        )
        XCTAssertFalse(
            firstLaunch.descendants(matching: .any)["dashboard.archiveUnavailable"].exists
        )
        XCTAssertTrue(firstLaunch.buttons["dashboard.toolbar.quickCapture"].isEnabled)
        XCTAssertTrue(
            firstLaunch.buttons["archive.recoveryNotice.reviewHistory"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            firstLaunch.buttons["archive.recoveryNotice.dismiss"]
                .waitForExistence(timeout: 5)
        )

        let openHealth = firstLaunch.buttons["archive.recoveryNotice.openHealth"]
        XCTAssertTrue(openHealth.waitForExistence(timeout: 5))
        clickElement(openHealth, in: firstLaunch)
        XCTAssertTrue(
            firstLaunch.descendants(matching: .any)["selfCheck.page"]
                .waitForExistence(timeout: 10)
        )
        let repairGroupTitle = firstLaunch.descendants(matching: .any)[
            "selfCheck.actions.repair.title"
        ]
        XCTAssertTrue(repairGroupTitle.waitForExistence(timeout: 5))
        let repairTitle = surfaceLabel(english: "Check and repair", simplifiedChinese: "检查与修复")
        // macOS exposes a heading as AXLabel and plain static text as AXValue.
        XCTAssertTrue([repairGroupTitle.label, repairGroupTitle.value as? String].contains(repairTitle))
        XCTAssertFalse(
            firstLaunch.descendants(matching: .any)["archive.recoveryNotice"].exists
        )
        firstLaunch.terminate()

        let acknowledgedRelaunch = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: false,
            archiveRecoveryNotice: true
        )
        acknowledgedRelaunch.launch()

        XCTAssertTrue(
            acknowledgedRelaunch.descendants(matching: .any)["pendingReview.page"]
                .waitForExistence(timeout: 10)
        )
        XCTAssertFalse(
            acknowledgedRelaunch.descendants(matching: .any)["archive.recoveryNotice"].exists
        )
        XCTAssertFalse(
            acknowledgedRelaunch.descendants(matching: .any)["dashboard.archiveUnavailable"].exists
        )
        acknowledgedRelaunch.terminate()
    }

    func testDashboardPendingReviewSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        let pausedFixture = try PropertyListSerialization.data(
            fromPropertyList: ["settings.trackingPaused": true],
            format: .binary,
            options: 0
        )
        app.launchEnvironment["CHRONICLE_UI_TEST_DEFAULTS_FIXTURE_BASE64"] = pausedFixture.base64EncodedString()
        app.launch()

        let pendingReviewSection = app.descendants(matching: .any)["dashboard.section.pendingReview"]
        XCTAssertTrue(pendingReviewSection.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["dashboard.toolbar.quickCapture"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dashboard.openPreferences"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.destinations"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dashboard.toolbar.quickCapture"].isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "dashboard.section.pendingReview").count, 1)
        XCTAssertFalse(app.buttons["dashboard.toolbar.pendingReview"].exists)
        XCTAssertFalse(app.buttons["dashboard.sidebar.pendingReview"].exists)
        XCTAssertFalse(app.buttons["dashboard.sidebar.quickNote"].exists)
        XCTAssertFalse(app.buttons["dashboard.sidebar.manualWork"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.sidebar.todayControl"].exists)
        XCTAssertFalse(app.buttons["dashboard.sidebar.quickLog"].exists)

        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.windows[
                surfaceLabel(english: "Chronicle — Pending Review", simplifiedChinese: "Chronicle — 待复盘")
            ].waitForExistence(timeout: 5),
            "Pending Review should own the main-window title"
        )
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Pending Review", simplifiedChinese: "待复盘")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pendingReview.refresh"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pendingReview.empty.addManualBlock"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pendingReview.addManualBlock"].exists)
        XCTAssertFalse(app.buttons["dashboard.toolbar.manualWork"].exists)
        recordWindow(app, "13-review")
        let resumeTracking = app.buttons["pendingReview.empty.resumeTracking"]
        XCTAssertTrue(resumeTracking.waitForExistence(timeout: 5))
        clickElement(resumeTracking, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !resumeTracking.exists })

        let emptyAddManualBlock = app.buttons["pendingReview.empty.addManualBlock"]
        XCTAssertTrue(emptyAddManualBlock.waitForExistence(timeout: 5))
        clickElement(emptyAddManualBlock, in: app)
        let manualBlockTitle = app.textFields["manualBlock.title"]
        XCTAssertTrue(manualBlockTitle.waitForExistence(timeout: 5))
        replaceText("Pending review draft smoke", in: manualBlockTitle, app: app)
        let manualBlockSave = app.buttons["manualBlock.save"]
        XCTAssertTrue(waitUntil(timeout: 5) { manualBlockSave.exists && manualBlockSave.isEnabled })

        app.typeKey("2", modifierFlags: [.command])
        XCTAssertTrue(
            manualBlockTitle.waitForExistence(timeout: 5),
            "A presented Pending Review editor must remain open during section shortcuts"
        )
        XCTAssertFalse(app.descendants(matching: .any)["timeline.workBlocks.page"].exists)

        recordWindow(app, "21-offline")
        manualBlockSave.doubleClick()

        let workBlockTitle = app.textFields.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                "workBlock.",
                ".title"
            )
        ).firstMatch
        XCTAssertTrue(workBlockTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(
            app.textFields.matching(
                NSPredicate(
                    format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                    "workBlock.",
                    ".title"
                )
            ).count,
            1,
            "A repeated save gesture must create exactly one manual work block"
        )

        XCTAssertTrue(app.buttons["pendingReview.addManualBlock"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.sessionFigures"].exists)
        XCTAssertFalse(app.buttons["pendingReview.mergeSelected"].exists)
        XCTAssertFalse(app.buttons["pendingReview.empty.addManualBlock"].exists)
        XCTAssertFalse(app.buttons["dashboard.toolbar.manualWork"].exists)
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "1 session", simplifiedChinese: "1 段")].exists)
        recordWindow(app, "22-review-edit")
        let completeReview = app.buttons["review.complete"]
        XCTAssertTrue(completeReview.waitForExistence(timeout: 5))
        XCTAssertEqual(
            completeReview.label,
            surfaceLabel(english: "Complete Review", simplifiedChinese: "完成复盘")
        )
        XCTAssertTrue(waitUntil(timeout: 5) { completeReview.isEnabled })
        let saveEditsPrompt = app.descendants(matching: .any)["pendingReview.complete.saveEdits"]
        XCTAssertFalse(saveEditsPrompt.exists)

        replaceText("Unsaved pending review draft", in: workBlockTitle, app: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !completeReview.isEnabled })
        XCTAssertTrue(saveEditsPrompt.waitForExistence(timeout: 5))

        let timelineNavSection = app.descendants(matching: .any)["dashboard.section.timeline"]
        let notesNavSection = app.descendants(matching: .any)["dashboard.section.notes"]
        XCTAssertTrue(timelineNavSection.waitForExistence(timeout: 5))
        XCTAssertTrue(notesNavSection.waitForExistence(timeout: 5))

        clickElement(timelineNavSection, in: app)
        let keepEditing = app.buttons["pendingReview.navigation.keepEditing"]
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        XCTAssertEqual(workBlockTitle.value as? String, "Unsaved pending review draft")

        app.typeKey("w", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        XCTAssertEqual(workBlockTitle.value as? String, "Unsaved pending review draft")

        app.typeKey("q", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        XCTAssertEqual(workBlockTitle.value as? String, "Unsaved pending review draft")

        app.typeKey("2", modifierFlags: [.command])
        let discardAndLeave = app.windows.buttons[
            surfaceLabel(english: "Discard Changes and Leave", simplifiedChinese: "放弃更改并离开")
        ]
        XCTAssertTrue(discardAndLeave.waitForExistence(timeout: 5))
        clickElement(discardAndLeave, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))

        app.typeKey("1", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        XCTAssertTrue(workBlockTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(workBlockTitle.value as? String, "Pending review draft smoke")

        let reviewNote = app.textFields["pendingReview.reviewNote"]
        XCTAssertTrue(reviewNote.waitForExistence(timeout: 5))
        replaceText("Unsaved review note", in: reviewNote, app: app)
        clickElement(notesNavSection, in: app)
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        XCTAssertEqual(reviewNote.value as? String, "Unsaved review note")

        replaceText("Unsaved pending review draft", in: workBlockTitle, app: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !completeReview.isEnabled })
        XCTAssertTrue(saveEditsPrompt.waitForExistence(timeout: 5))

        let titleIdentifier = workBlockTitle.identifier
        XCTAssertTrue(titleIdentifier.hasPrefix("workBlock."))
        XCTAssertTrue(titleIdentifier.hasSuffix(".title"))
        let workBlockIdentifier = String(titleIdentifier.dropLast(".title".count))
        let saveWorkBlock = app.buttons["\(workBlockIdentifier).save"]
        XCTAssertTrue(waitUntil(timeout: 5) { saveWorkBlock.exists && saveWorkBlock.isEnabled })
        XCTAssertEqual(
            saveWorkBlock.label,
            surfaceLabel(english: "Save", simplifiedChinese: "保存")
        )
        clickElement(saveWorkBlock, in: app)
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                completeReview.isEnabled && !saveEditsPrompt.exists
            }
        )

        let selectWorkBlock = app.buttons["\(workBlockIdentifier).select"]
        XCTAssertTrue(selectWorkBlock.waitForExistence(timeout: 5))
        XCTAssertEqual(
            selectWorkBlock.label,
            surfaceLabel(english: "Select session", simplifiedChinese: "选中此时段")
        )
        clickElement(selectWorkBlock, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.batchControls"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.batchTag"].waitForExistence(timeout: 5))
        recordWindow(app, "23-batch")
        let batchApply = app.buttons["pendingReview.batchApply"]
        XCTAssertTrue(batchApply.waitForExistence(timeout: 5))
        XCTAssertTrue(batchApply.isEnabled)
        clickElement(batchApply, in: app)
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                !app.descendants(matching: .any)["pendingReview.batchControls"].exists
                    && completeReview.isEnabled
            }
        )

        let integrationsNavSection = app.descendants(matching: .any)["dashboard.section.integrations"]
        let insightsNavSection = app.descendants(matching: .any)["dashboard.section.insights"]
        XCTAssertTrue(integrationsNavSection.waitForExistence(timeout: 5))
        XCTAssertTrue(insightsNavSection.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.section.overview"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.section.markers"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.section.stats"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.section.reports"].exists)

        clickElement(completeReview, in: app)
        XCTAssertTrue(app.buttons["pendingReview.empty.addManualBlock"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.status"].waitForExistence(timeout: 5))
        let viewSavedReview = app.buttons["pendingReview.complete.viewTimeline"]
        XCTAssertTrue(viewSavedReview.waitForExistence(timeout: 5))
        XCTAssertEqual(
            viewSavedReview.label,
            surfaceLabel(english: "View Saved Review", simplifiedChinese: "查看这次复盘")
        )

        let postReviewManualBlock = app.buttons["pendingReview.empty.addManualBlock"]
        XCTAssertTrue(postReviewManualBlock.waitForExistence(timeout: 5))
        clickElement(postReviewManualBlock, in: app)
        let postReviewManualTitle = app.textFields["manualBlock.title"]
        XCTAssertTrue(postReviewManualTitle.waitForExistence(timeout: 5))
        let manualBlockCancel = app.buttons["manualBlock.cancel"]
        XCTAssertTrue(manualBlockCancel.waitForExistence(timeout: 5))
        clickElement(manualBlockCancel, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !postReviewManualTitle.exists })
        XCTAssertTrue(viewSavedReview.exists && viewSavedReview.isHittable)

        clickElement(postReviewManualBlock, in: app)
        XCTAssertTrue(postReviewManualTitle.waitForExistence(timeout: 5))
        replaceText("Late context", in: postReviewManualTitle, app: app)
        let postReviewSave = app.buttons["manualBlock.save"]
        XCTAssertTrue(waitUntil(timeout: 5) { postReviewSave.exists && postReviewSave.isEnabled })
        // The new sheet avoids all previously reviewed time. Simulate a second
        // review committed *after* the suggested dates were chosen. The first
        // snapshot and its frozen blocks must remain untouched.
        let database = workspace.appSupportRoot.appendingPathComponent("activity.sqlite")
        let oldCheckpoint = try XCTUnwrap(sqliteInteger(
            database: database, query: "SELECT MAX(checkpoint_after) FROM ReviewSnapshots;"
        ))
        let newCheckpoint = Int(Date().timeIntervalSince1970)
        XCTAssertGreaterThan(newCheckpoint, oldCheckpoint)
        try executeFixtureSQL("""
            INSERT INTO ReviewSnapshots(range_start, range_end, completed_at, checkpoint_after, notes_capture_version)
            VALUES (\(oldCheckpoint), \(newCheckpoint), \(newCheckpoint), \(newCheckpoint), 1);
            """, in: database)
        clickElement(postReviewSave, in: app)
        let saveStatus = app.descendants(matching: .any)["manualBlock.saveStatus"]
        XCTAssertTrue(saveStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(postReviewManualTitle.exists)
        XCTAssertEqual(postReviewManualTitle.value as? String, "Late context")
        XCTAssertTrue(waitUntil(timeout: 5) { postReviewSave.isEnabled })
        let expectedConflict = surfaceLabel(
            english: "This time is already in a saved review. Choose a later time or revise that review in Timeline.",
            simplifiedChinese: "这段时间已经复盘。请选择更晚的时间，或在时间线中修订那次复盘。"
        )
        XCTAssertTrue(accessibilityText(saveStatus).contains(expectedConflict), accessibilityText(saveStatus))
        XCTAssertEqual(sqliteInteger(
            database: database, query: "SELECT COUNT(*) FROM WorkBlocks WHERE reviewed_snapshot_id IS NULL;"
        ), 0)
        clickElement(manualBlockCancel, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !postReviewManualTitle.exists })
        XCTAssertTrue(viewSavedReview.exists && viewSavedReview.isHittable)

        clickElement(viewSavedReview, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))
        let savedReviewFocusTitle = app.descendants(matching: .any)["timeline.workBlocks.focus.title"]
        XCTAssertTrue(savedReviewFocusTitle.waitForExistence(timeout: 5))
        XCTAssertTrue(
            displayedText(savedReviewFocusTitle).contains(
                surfaceLabel(english: "Saved review", simplifiedChinese: "已保存复盘")
            )
        )
        recordWindow(app, "14-timeline")
        let reviewedSummary = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                "timeline.workBlock.reviewed:",
                ".summary"
            )
        ).firstMatch
        XCTAssertTrue(reviewedSummary.waitForExistence(timeout: 5))
        XCTAssertTrue(reviewedSummary.label.contains("Unsaved pending review draft"))
        XCTAssertTrue(
            reviewedSummary.label.contains(
                surfaceLabel(english: "Reviewed", simplifiedChinese: "已复盘")
            )
        )
        XCTAssertTrue(
            reviewedSummary.label.contains(
                surfaceLabel(english: "Included in saved review", simplifiedChinese: "属于这次复盘")
            ),
            reviewedSummary.label
        )
        let reviewHistory = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "timeline.review.", ".history")
        ).firstMatch
        let reviseReview = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "timeline.review.", ".revise")
        ).firstMatch
        XCTAssertTrue(reviewHistory.waitForExistence(timeout: 5))
        XCTAssertTrue(reviseReview.waitForExistence(timeout: 5))

        clickElement(reviewHistory, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["reviewHistory.sheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "reviewHistory.snapshot."))
                .firstMatch
                .waitForExistence(timeout: 5)
        )
        let closeReviewHistory = app.buttons["reviewHistory.close"]
        XCTAssertTrue(closeReviewHistory.waitForExistence(timeout: 5))
        clickElement(closeReviewHistory, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !app.descendants(matching: .any)["reviewHistory.sheet"].exists })

        clickElement(reviseReview, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["reviewRevision.sheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["reviewRevision.heading"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reviewRevision.save"].waitForExistence(timeout: 5))
        let cancelRevision = app.buttons["reviewRevision.cancel"]
        XCTAssertTrue(cancelRevision.waitForExistence(timeout: 5))
        clickElement(cancelRevision, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !app.descendants(matching: .any)["reviewRevision.sheet"].exists })

        app.typeKey("1", modifierFlags: [.command])
        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(english: "You’re caught up", simplifiedChinese: "暂无待复盘记录")
            ].waitForExistence(timeout: 5)
        )

        app.terminate()
    }

    func testPendingReviewCaptureFailureEmptyStateSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let database = workspace.appSupportRoot.appendingPathComponent("activity.sqlite")
        let runtimeAnchor = Int64(Date().timeIntervalSince1970) - 180
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            productionLikeRuntimeFixture: .automaticCaptureWriteFailure,
            runtimeAnchorEpoch: runtimeAnchor
        )
        app.launch()

        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(
                    english: "Some activity wasn’t saved",
                    simplifiedChinese: "部分活动未能保存"
                )
            ].waitForExistence(timeout: 5)
        )
        XCTAssertFalse(
            app.staticTexts[
                surfaceLabel(
                    english: "You’re caught up",
                    simplifiedChinese: "暂无待复盘记录"
                )
            ].exists
        )
        XCTAssertFalse(
            app.staticTexts.matching(
                NSPredicate(
                    format: "label CONTAINS %@",
                    surfaceLabel(
                        english: "recording in the background",
                        simplifiedChinese: "正在后台记录"
                    )
                )
            ).firstMatch.exists,
            "A capture-delivery failure must never retain the recording promise."
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM RawEvents WHERE bundle_id = 'com.chronicle.ui-fixture.editor';"
            ),
            0,
            "The injected foreground observation must fail in the real RawEvents write path."
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM Activities WHERE bundle_id = 'com.chronicle.ui-fixture.editor';"
            ),
            0,
            "A failed raw-event write must never reach SessionNormalizer."
        )
        XCTAssertEqual(
            sqliteInteger(database: database, query: "SELECT COUNT(*) FROM WorkBlocks;"),
            0,
            "A failed raw-event write must never project review work."
        )

        clickElement(app.descendants(matching: .any)["dashboard.section.time"], in: app)
        XCTAssertTrue(app.buttons["time.openHealth"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["time.empty"].waitForExistence(timeout: 5))
        clickElement(app.descendants(matching: .any)["dashboard.section.pendingReview"], in: app)
        let openHealth = app.buttons["pendingReview.empty.openHealth"]
        XCTAssertTrue(openHealth.waitForExistence(timeout: 5))
        XCTAssertEqual(
            openHealth.label,
            surfaceLabel(english: "Open App Health", simplifiedChinese: "打开运行状况")
        )
        clickElement(openHealth, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["selfCheck.page"]
                .waitForExistence(timeout: 10)
        )
        app.terminate()
    }

    func testProductionLikeRuntimeReviewJourney() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let database = workspace.appSupportRoot.appendingPathComponent("activity.sqlite")
        let runtimeAnchor = Int64(Date().timeIntervalSince1970) - 180
        let fixtureTitle = "Chronicle Runtime Journey"
        let fixtureBundle = "com.chronicle.ui-fixture.editor"
        let reviewedNoteText = "Journey decision note"
        let editedLiveNoteText = "Journey live note edited"
        let app = makeApp(
            route: nil,
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            productionLikeRuntimeFixture: .automaticCaptureSuccess,
            runtimeAnchorEpoch: runtimeAnchor,
            clearDefaultsOnTerminate: false
        )
        app.launch()

        let onboardingNext = app.buttons["onboarding.next.value"]
        XCTAssertTrue(onboardingNext.waitForExistence(timeout: 10))
        clickElement(onboardingNext, in: app)
        let privacyNext = app.buttons["onboarding.next.privacy"]
        XCTAssertTrue(privacyNext.waitForExistence(timeout: 5))
        clickElement(privacyNext, in: app)
        let finishOnboarding = app.buttons["onboarding.finish"]
        XCTAssertTrue(finishOnboarding.waitForExistence(timeout: 5))
        clickElement(finishOnboarding, in: app)

        XCTAssertTrue(app.descendants(matching: .any)["time.page"].waitForExistence(timeout: 10))
        clickElement(app.descendants(matching: .any)["dashboard.section.pendingReview"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM RawEvents WHERE (bundle_id = '\(fixtureBundle)' AND ts = \(runtimeAnchor)) OR (bundle_id = 'com.Chronicle.Chronicle' AND ts = \(runtimeAnchor + 60));",
                expectedMinimum: 2,
                timeout: 20
            ),
            "The deterministic foreground source did not traverse the real RawEvents writer."
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM RawEvents WHERE bundle_id = '\(fixtureBundle)' AND ts = \(runtimeAnchor);"
            ),
            1,
            "The captured-app foreground observation must be persisted exactly once."
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM RawEvents WHERE bundle_id = 'com.Chronicle.Chronicle' AND ts = \(runtimeAnchor + 60);"
            ),
            1,
            "Chronicle's ignored self-activation must persist the exact session-closing boundary."
        )
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM Activities WHERE bundle_id = '\(fixtureBundle)' AND start_time = \(runtimeAnchor) AND end_time = \(runtimeAnchor + 60);",
                expectedMinimum: 1,
                timeout: 20
            ),
            "SessionNormalizer did not close the durable automatic Activity at the injected boundary."
        )
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM WorkBlocks WHERE source = 'inferred' AND inferred_title = '\(fixtureTitle)' AND reviewed_snapshot_id IS NULL;",
                expectedMinimum: 1,
                timeout: 20
            ),
            "WorkBlockProjectionService did not create review work from the Activity."
        )

        let automaticTitleField = app.textFields.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND value == %@",
                "workBlock.",
                fixtureTitle
            )
        ).firstMatch
        XCTAssertTrue(
            automaticTitleField.waitForExistence(timeout: 20),
            "Pending Review did not update from the live projection notification."
        )
        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(english: "Automatic", simplifiedChinese: "自动记录")
            ].waitForExistence(timeout: 5)
        )

        app.typeKey("3", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 5))
        let noteDraft = app.textFields["notes.capture.text"]
        XCTAssertTrue(noteDraft.waitForExistence(timeout: 5))
        replaceText(reviewedNoteText, in: noteDraft, app: app)
        let saveNote = app.buttons["notes.capture.save"]
        XCTAssertTrue(waitUntil(timeout: 5) { saveNote.exists && saveNote.isEnabled })
        clickElement(saveNote, in: app)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM Markers WHERE text = '\(reviewedNoteText)';",
                expectedMinimum: 1,
                timeout: 10
            ),
            "The point Note did not persist through the Notes Library UI."
        )
        let pointNoteID = try XCTUnwrap(
            sqliteInteger(
                database: database,
                query: "SELECT id FROM Markers WHERE text = '\(reviewedNoteText)' ORDER BY id DESC LIMIT 1;"
            )
        )
        let pointNoteTimestamp = try XCTUnwrap(
            sqliteInteger(
                database: database,
                query: "SELECT timestamp FROM Markers WHERE id = \(pointNoteID);"
            )
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["notes.item.point:\(pointNoteID)"]
                .waitForExistence(timeout: 10)
        )
        XCTAssertTrue(
            waitUntil(timeout: 3) {
                Int(Date().timeIntervalSince1970) > pointNoteTimestamp
            },
            "The review cutoff must advance past the point Note's second-exclusive boundary."
        )

        app.typeKey("1", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))
        let refreshPendingReview = app.buttons["pendingReview.refresh"]
        XCTAssertTrue(waitUntil(timeout: 10) {
            refreshPendingReview.exists && refreshPendingReview.isEnabled
        })
        clickElement(refreshPendingReview, in: app)
        let pendingReviewScroll = app.scrollViews["pendingReview.page"]
        XCTAssertTrue(pendingReviewScroll.waitForExistence(timeout: 5))
        let pendingNoteSection = app.descendants(matching: .any)["pendingReview.notes"]
        for _ in 0..<8 where !pendingNoteSection.exists {
            pendingReviewScroll.scroll(byDeltaX: 0, deltaY: -350)
        }
        XCTAssertTrue(pendingNoteSection.waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(
                    english: "Notes to review",
                    simplifiedChinese: "待复盘的笔记"
                )
            ].waitForExistence(timeout: 5)
        )
        let pendingPointNote = app.descendants(matching: .any)[
            "pendingReview.note.point:\(pointNoteID)"
        ]
        XCTAssertTrue(pendingPointNote.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[reviewedNoteText].waitForExistence(timeout: 5))

        let completeReview = app.buttons["review.complete"]
        XCTAssertTrue(completeReview.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 10) { completeReview.isEnabled })
        for _ in 0..<12 where !completeReview.isHittable {
            pendingReviewScroll.scroll(byDeltaX: 0, deltaY: -450)
        }
        XCTAssertTrue(
            completeReview.isHittable,
            "The production-like journey could not reveal the Complete Review action."
        )
        clickElement(completeReview, in: app)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshots;",
                expectedMinimum: 1,
                timeout: 20
            ),
            "Completing review did not commit a ReviewSnapshot."
        )
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshotBlocks WHERE title = '\(fixtureTitle)';",
                expectedMinimum: 1,
                timeout: 20
            ),
            "The immutable review snapshot did not retain the automatic work block."
        )
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM WorkBlocks WHERE inferred_title = '\(fixtureTitle)' AND reviewed_snapshot_id IS NOT NULL;",
                expectedMinimum: 1,
                timeout: 20
            ),
            "The source WorkBlock was not frozen to its completed review."
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshotNotes WHERE kind = 'point' AND source_id = \(pointNoteID) AND text = '\(reviewedNoteText)';"
            ),
            1,
            "The completed review must freeze the exact point Note."
        )
        let reviewSnapshotID = try XCTUnwrap(
            sqliteInteger(
                database: database,
                query: "SELECT snapshot_id FROM ReviewSnapshotNotes WHERE kind = 'point' AND source_id = \(pointNoteID) ORDER BY id DESC LIMIT 1;"
            )
        )

        let viewTimeline = app.buttons["pendingReview.complete.viewTimeline"]
        XCTAssertTrue(viewTimeline.waitForExistence(timeout: 10))
        for _ in 0..<12 where !viewTimeline.isHittable {
            pendingReviewScroll.scroll(byDeltaX: 0, deltaY: 450)
        }
        XCTAssertTrue(
            viewTimeline.isHittable,
            "The completed-review handoff could not reveal its Timeline action."
        )
        clickElement(viewTimeline, in: app)

        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))
        let reviewedSummary = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@ AND label CONTAINS %@",
                "timeline.workBlock.reviewed:",
                ".summary",
                fixtureTitle
            )
        ).firstMatch
        XCTAssertTrue(reviewedSummary.waitForExistence(timeout: 10))
        XCTAssertTrue(
            reviewedSummary.label.contains(
                surfaceLabel(english: "Reviewed", simplifiedChinese: "已复盘")
            )
        )
        let frozenTimelineNote = app.descendants(matching: .any)[
            "timeline.reviewNote.\(reviewSnapshotID):0"
        ]
        XCTAssertTrue(frozenTimelineNote.waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.staticTexts[reviewedNoteText].waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(english: "Saved note", simplifiedChinese: "复盘中的笔记")
            ].waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.windows[
                surfaceLabel(english: "Chronicle — Timeline", simplifiedChinese: "Chronicle — 时间线")
            ].waitForExistence(timeout: 5),
            "Timeline should own the main-window title"
        )
        let timelineRefresh = app.buttons["timeline.workBlocks.refresh"]
        XCTAssertTrue(timelineRefresh.waitForExistence(timeout: 5))
        XCTAssertEqual(
            timelineRefresh.label,
            surfaceLabel(english: "Refresh", simplifiedChinese: "刷新")
        )
        let timelineSearch = app.textFields["timeline.workBlocks.search"]
        XCTAssertTrue(timelineSearch.waitForExistence(timeout: 5))
        replaceText("Focus", in: timelineSearch, app: app)
        XCTAssertEqual(timelineSearch.value as? String, "Focus")

        let clearTimelineSearch = app.buttons["timeline.workBlocks.clearSearch"]
        XCTAssertTrue(clearTimelineSearch.waitForExistence(timeout: 5))
        XCTAssertEqual(
            clearTimelineSearch.label,
            surfaceLabel(english: "Clear search", simplifiedChinese: "清空搜索")
        )
        let resetTimelineFilters = app.buttons["timeline.workBlocks.resetFilters"]
        XCTAssertTrue(resetTimelineFilters.waitForExistence(timeout: 5))
        XCTAssertTrue(resetTimelineFilters.isEnabled)
        XCTAssertEqual(
            resetTimelineFilters.label,
            surfaceLabel(english: "Reset Filters", simplifiedChinese: "重置筛选")
        )
        clickElement(resetTimelineFilters, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !clearTimelineSearch.exists })

        app.typeKey("3", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 5))
        let reviewedBadge = app.descendants(matching: .any)[
            "notes.item.point:\(pointNoteID).reviewStatus"
        ]
        XCTAssertTrue(reviewedBadge.waitForExistence(timeout: 10))
        XCTAssertEqual(
            displayedText(reviewedBadge),
            surfaceLabel(english: "Saved reviews · 1", simplifiedChinese: "已存入 1 次复盘")
        )

        let editReviewedNote = app.buttons["notes.item.point:\(pointNoteID).edit"]
        XCTAssertTrue(editReviewedNote.waitForExistence(timeout: 5))
        XCTAssertEqual(
            editReviewedNote.label,
            surfaceLabel(english: "Edit Note", simplifiedChinese: "编辑笔记")
        )
        clickElement(editReviewedNote, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["notes.edit.sheet"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts[
                surfaceLabel(
                    english: "Saved reviews (1) keep the original text. Your changes apply only to Notes.",
                    simplifiedChinese: "修改只在「笔记」里生效。已有 1 次复盘保存了这条笔记的原文。"
                )
            ].waitForExistence(timeout: 5)
        )
        let editText = app.textViews["notes.edit.text"]
        XCTAssertTrue(editText.waitForExistence(timeout: 5))
        replaceText(editedLiveNoteText, in: editText, app: app)
        let saveEditedNote = app.buttons["notes.edit.save"]
        XCTAssertTrue(waitUntil(timeout: 5) { saveEditedNote.exists && saveEditedNote.isEnabled })
        clickElement(saveEditedNote, in: app)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: database,
                query: "SELECT COUNT(*) FROM Markers WHERE id = \(pointNoteID) AND text = '\(editedLiveNoteText)';",
                expectedMinimum: 1,
                timeout: 10
            )
        )
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshotNotes WHERE snapshot_id = \(reviewSnapshotID) AND text = '\(reviewedNoteText)';"
            ),
            1,
            "Editing Notes Library must not rewrite frozen review history."
        )
        XCTAssertTrue(waitUntil(timeout: 5) {
            !app.descendants(matching: .any)["notes.edit.sheet"].exists
        })

        let deleteReviewedNote = app.buttons["notes.item.point:\(pointNoteID).delete"]
        XCTAssertTrue(deleteReviewedNote.waitForExistence(timeout: 10))
        clickElement(deleteReviewedNote, in: app)
        let reviewedDeletionMessage = surfaceLabel(
            english: "“\(editedLiveNoteText)” will be deleted from Notes. Your saved review will keep its copy.",
            simplifiedChinese: "将从「笔记」中删除“\(editedLiveNoteText)”。已保存的那次复盘仍会保留原文。"
        )
        XCTAssertTrue(app.staticTexts[reviewedDeletionMessage].waitForExistence(timeout: 5))
        let confirmDelete = app.windows.buttons[
            surfaceLabel(english: "Delete Note", simplifiedChinese: "删除笔记")
        ]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        clickElement(confirmDelete, in: app)
        XCTAssertTrue(waitUntil(timeout: 10) {
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM Markers WHERE id = \(pointNoteID);"
            ) == 0
        })
        XCTAssertEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshotNotes WHERE snapshot_id = \(reviewSnapshotID) AND text = '\(reviewedNoteText)';"
            ),
            1,
            "Deleting a live Note must retain the frozen reviewed copy."
        )

        app.typeKey("2", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 5))
        let frozenAfterLiveDeletion = app.descendants(matching: .any)[
            "timeline.reviewNote.\(reviewSnapshotID):0"
        ]
        XCTAssertTrue(frozenAfterLiveDeletion.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[reviewedNoteText].waitForExistence(timeout: 5))

        app.typeKey("4", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.page"].waitForExistence(timeout: 5))

        app.typeKey("5", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 5))

        app.typeKey("1", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["pendingReview.page"].waitForExistence(timeout: 5))

        app.typeKey("2", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 5))

        app.terminate()
        XCTAssertTrue(
            waitUntil(timeout: 10) { app.state == .notRunning },
            "The first production-like process did not exit before the persistence relaunch."
        )

        let relaunch = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: false,
            productionLikeRuntimeFixture: .noEvents,
            clearDefaultsOnTerminate: true
        )
        relaunch.launch()
        XCTAssertFalse(relaunch.buttons["onboarding.next.value"].waitForExistence(timeout: 1.5))
        let timelineSection = relaunch.descendants(matching: .any)["dashboard.section.timeline"]
        XCTAssertTrue(timelineSection.waitForExistence(timeout: 10))
        clickElement(timelineSection, in: relaunch)
        XCTAssertTrue(relaunch.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))
        let persistedReviewedSummary = relaunch.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@ AND label CONTAINS %@",
                "timeline.workBlock.reviewed:",
                ".summary",
                fixtureTitle
            )
        ).firstMatch
        XCTAssertTrue(
            persistedReviewedSummary.waitForExistence(timeout: 15),
            "The completed automatic review did not survive a production-like relaunch."
        )
        let persistedFrozenNote = relaunch.descendants(matching: .any)[
            "timeline.reviewNote.\(reviewSnapshotID):0"
        ]
        XCTAssertTrue(
            persistedFrozenNote.waitForExistence(timeout: 15),
            "The frozen reviewed Note did not survive deleting its live source and relaunching."
        )
        XCTAssertTrue(relaunch.staticTexts[reviewedNoteText].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(
            sqliteInteger(
                database: database,
                query: "SELECT COUNT(*) FROM ReviewSnapshotBlocks WHERE title = '\(fixtureTitle)';"
            ) ?? 0,
            1
        )
        relaunch.terminate()
    }

    func testDashboardNotesLibrarySmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        let notesSection = app.descendants(matching: .any)["dashboard.section.notes"]
        XCTAssertTrue(notesSection.waitForExistence(timeout: 10))
        clickElement(notesSection, in: app)

        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["notes.refresh"].waitForExistence(timeout: 5))
        let notesSearch = app.textFields["notes.search"]
        XCTAssertTrue(notesSearch.waitForExistence(timeout: 5))
        recordWindow(app, "15-notes")
        replaceText("Decision", in: notesSearch, app: app)
        let clearNotesSearch = app.buttons["notes.clearSearch"]
        XCTAssertTrue(clearNotesSearch.waitForExistence(timeout: 5))
        XCTAssertEqual(
            clearNotesSearch.label,
            surfaceLabel(english: "Clear search", simplifiedChinese: "清空搜索")
        )
        clickElement(clearNotesSearch, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { !clearNotesSearch.exists })
        let noteDraft = app.textFields["notes.capture.text"]
        XCTAssertTrue(noteDraft.waitForExistence(timeout: 5))
        let saveNote = app.buttons["notes.capture.save"]
        XCTAssertTrue(saveNote.waitForExistence(timeout: 5))
        XCTAssertEqual(
            saveNote.label,
            surfaceLabel(english: "Save Note", simplifiedChinese: "保存笔记")
        )

        replaceText("Unsaved notes draft", in: noteDraft, app: app)
        XCTAssertTrue(waitUntil(timeout: 5) { saveNote.isEnabled })

        let timelineSection = app.descendants(matching: .any)["dashboard.section.timeline"]
        XCTAssertTrue(timelineSection.waitForExistence(timeout: 5))
        clickElement(timelineSection, in: app)
        let keepEditing = app.buttons["notes.navigation.keepEditing"]
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        XCTAssertEqual(
            keepEditing.label,
            surfaceLabel(english: "Continue Editing", simplifiedChinese: "继续编辑")
        )
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 5))
        XCTAssertEqual(noteDraft.value as? String, "Unsaved notes draft")
        XCTAssertTrue(waitUntil(timeout: 5) { hasKeyboardFocus(noteDraft) })

        app.typeKey("w", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertEqual(noteDraft.value as? String, "Unsaved notes draft")

        app.typeKey("q", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertEqual(noteDraft.value as? String, "Unsaved notes draft")
        XCTAssertNotEqual(app.state, .notRunning)

        app.typeKey("2", modifierFlags: [.command])
        let discardAndLeave = app.windows.buttons["notes.navigation.discard"]
        XCTAssertTrue(discardAndLeave.waitForExistence(timeout: 5))
        XCTAssertEqual(
            discardAndLeave.label,
            surfaceLabel(english: "Discard Note and Leave", simplifiedChinese: "放弃笔记并离开")
        )
        clickElement(discardAndLeave, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))

        app.typeKey("3", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["notes.page"].waitForExistence(timeout: 5))
        let reopenedDraft = app.textFields["notes.capture.text"]
        XCTAssertTrue(reopenedDraft.waitForExistence(timeout: 5))
        XCTAssertNotEqual(reopenedDraft.value as? String, "Unsaved notes draft")
        XCTAssertFalse(app.buttons["notes.capture.save"].isEnabled)

        app.terminate()
    }

    @MainActor
    func testTimeOverviewSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let first = makeApp(route: "dashboard", language: surfaceLanguage, workspace: workspace, resetState: true)
        first.launch()
        clickElement(first.descendants(matching: .any)["dashboard.section.time"], in: first)
        XCTAssertTrue(first.descendants(matching: .any)["time.empty"].waitForExistence(timeout: 8))
        recordWindow(first, "04-empty")
        first.terminate()
        XCTAssertTrue(first.wait(for: .notRunning, timeout: 5))

        let database = workspace.appSupportRoot.appendingPathComponent("activity.sqlite")
        try insertTimeExample(into: database)
        let app = makeApp(route: "dashboard", language: surfaceLanguage, workspace: workspace, resetState: false)
        app.launch()
        clickElement(app.descendants(matching: .any)["dashboard.section.time"], in: app)
        clickElement(app.buttons["time.previous"], in: app)
        let study = app.buttons["time.learning"]
        XCTAssertTrue(study.waitForExistence(timeout: 8))
        XCTAssertTrue(study.label.contains(surfaceLabel(english: "3h 40m", simplifiedChinese: "3 小时 40 分")))
        XCTAssertTrue(app.buttons["time.invested"].label.contains(
            surfaceLabel(english: "5h 50m", simplifiedChinese: "5 小时 50 分")
        ))
        let main = app.windows.firstMatch
        XCTAssertEqual(app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "Chronicle")).count, 1)
        // Capture the default frame. Cropping its left or right edge can leave
        // a toolbar button partly clickable while cutting its label in half.
        let screens = NSScreen.screens
        let origin = try XCTUnwrap(screens.first).frame.maxY
        XCTAssertTrue(screens.contains { screen in
            let rect = screen.frame
            let bounds = CGRect(x: rect.minX, y: origin - rect.maxY, width: rect.width, height: rect.height)
            return bounds.insetBy(dx: -1, dy: -1).contains(main.frame)
        }, "New window must fit a screen without resizing. \(main.frame)")
        XCTAssertTrue(app.buttons["dashboard.openPreferences"].isHittable)
        XCTAssertTrue(app.buttons["dashboard.section.time"].isHittable)
        XCTAssertTrue(app.buttons["dashboard.toolbar.manualWork"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dashboard.toolbar.manualWork"].isHittable)
        let screenshot = XCTAttachment(screenshot: main.screenshot())
        screenshot.name = "Chronicle-Time-\(surfaceLanguage)"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // The two totals overlap. Confirm their actual drill-downs, not just
        // the numbers drawn on the overview, without changing the fixture.
        let deep = app.buttons["time.deep"]
        XCTAssertTrue(deep.waitForExistence(timeout: 5) && deep.isHittable)
        let studyFrame = study.frame
        let deepFrame = deep.frame
        for (control, duration, included, excluded, step) in [
            (study, surfaceLabel(english: "3h 40m", simplifiedChinese: "3 小时 40 分"), "Anki", "Atlas", "57-learning"),
            (deep, surfaceLabel(english: "5h 20m", simplifiedChinese: "5 小时 20 分"), "Atlas", "Anki", "58-deep")
        ] {
            control.hover()
            XCTAssertEqual(study.frame, studyFrame)
            XCTAssertEqual(deep.frame, deepFrame)
            recordWindow(app, step)
            clickElement(control, in: app)
            let sum = app.descendants(matching: .any)["time.records.duration"]
            XCTAssertTrue(sum.waitForExistence(timeout: 5))
            XCTAssertTrue(accessibilityText(sum).contains(duration), accessibilityText(sum))
            XCTAssertTrue(app.staticTexts[included].waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts[excluded].exists)
            XCTAssertTrue(app.staticTexts["ST447"].exists)
            clickElement(app.buttons["time.records.done"], in: app)
            XCTAssertTrue(waitUntil(timeout: 5) { !sum.exists && control.isHittable })
        }
        let observed = app.buttons["time.observed"]
        XCTAssertTrue(observed.waitForExistence(timeout: 5))
        XCTAssertTrue(observed.label.contains(surfaceLabel(english: "7h 05m", simplifiedChinese: "7 小时 05 分")))
        clickElement(observed, in: app)
        let filter = app.textFields["time.records.search"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        replaceText("ST447", in: filter, app: app)
        XCTAssertTrue(app.staticTexts["ST447"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { !app.staticTexts["Atlas"].exists })
        let matchingTime = app.descendants(matching: .any)["time.records.duration"]
        let expectedTime = surfaceLabel(english: "1h 30m", simplifiedChinese: "1 小时 30 分")
        XCTAssertTrue(waitUntil(timeout: 5) { self.accessibilityText(matchingTime).contains(expectedTime) })
        clickElement(app.buttons["time.records.done"], in: app)
        clickElement(app.buttons["time.kind.study"], in: app)
        XCTAssertTrue(app.staticTexts["ST447"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Atlas"].exists)
        recordWindow(app, "06-records")
        clickElement(app.descendants(matching: .any)["time.records.correct"].firstMatch, in: app)
        let subject = app.textFields["time.correction.subject"]
        replaceText("Study lab", in: subject, app: app)
        recordWindow(app, "07-correction")
        clickElement(app.buttons["time.correction.save"], in: app)
        XCTAssertTrue(waitUntil(timeout: 8) {
            !app.descendants(matching: .any)["time.records.page"].exists &&
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Study lab")).firstMatch.exists
        }, "The corrected subject should appear on the overview.")
        let week = app.radioGroups["time.range"].radioButtons[surfaceLabel(english: "Week", simplifiedChinese: "周")]
        clickElement(week, in: app)
        recordWindow(app, "53-week")
        clickElement(app.buttons["time.report"], in: app)
        let report = app.staticTexts["time.report.body"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        let text = try XCTUnwrap(report.value as? String)
        recordWindow(app, "08-report")
        XCTAssertTrue(text.contains("Study lab"), text)
        XCTAssertFalse(text.contains("Lecture notes"))
        let leisure = surfaceLabel(english: "Leisure", simplifiedChinese: "休闲")
        XCTAssertFalse(text.contains(leisure))
        clickElement(app.descendants(matching: .any)["time.report.includeAll"], in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { (report.value as? String)?.contains(leisure) == true })
        clickElement(app.buttons["time.report.done"], in: app)
        clickElement(app.buttons["time.today"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["time.empty"].waitForExistence(timeout: 5))

        // The reviewed-work views must still resolve the same retained activity.
        clickElement(app.descendants(matching: .any)["dashboard.section.insights"], in: app)
        clickElement(app.buttons["insights.workBlocks.previous"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.focus.card"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.switching.card"].waitForExistence(timeout: 5))
        recordWindow(app, "09-insights")
        let range = app.radioGroups["insights.workBlocks.range"]
        clickElement(range.radioButtons[surfaceLabel(english: "Week", simplifiedChinese: "周")], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.weeklyStructure.card"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[
            surfaceLabel(english: "Daily work structure", simplifiedChinese: "每天的时间分配")
        ].waitForExistence(timeout: 5))
        clickElement(range.radioButtons[surfaceLabel(english: "Year", simplifiedChinese: "年")], in: app)
        XCTAssertTrue(app.staticTexts[
            surfaceLabel(english: "Time by month", simplifiedChinese: "每月时长")
        ].waitForExistence(timeout: 5))
    }

    /// Only synthetic observations, in the same fresh encrypted workspace the test just created.
    private func insertTimeExample(into database: URL) throws {
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let morning = try XCTUnwrap(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: yesterday))
        let start = Int64(morning.timeIntervalSince1970)
        let sql = """
        INSERT INTO Activities(start_time, end_time, app_name, bundle_id, window_title, is_idle) VALUES
        (\(start), \(start + 90 * 60), 'Safari', 'com.apple.Safari', 'ST447 • Lecture notes', 0),
        (\(start + 90 * 60), \(start + 110 * 60), 'Mail', 'com.apple.mail', NULL, 0),
        (\(start + 120 * 60), \(start + 180 * 60), 'Preview', 'com.apple.Preview', 'Machine learning', 0),
        (\(start + 180 * 60), \(start + 205 * 60), 'Safari', 'com.apple.Safari', 'Concert - YouTube', 0),
        (\(start + 205 * 60), \(start + 215 * 60), 'Idle', NULL, NULL, 1),
        (\(start + 240 * 60), \(start + 370 * 60), 'Xcode', 'com.apple.dt.Xcode', 'Atlas — AtlasApp.swift', 0),
        (\(start + 380 * 60), \(start + 420 * 60), 'Safari', 'com.apple.Safari', 'Quantum mechanics', 0),
        (\(start + 420 * 60), \(start + 450 * 60), 'Anki', 'net.ankiweb.dtop', NULL, 0),
        (\(start + 460 * 60), \(start + 480 * 60), 'Safari', 'com.apple.Safari', NULL, 0);
        """
        try executeFixtureSQL(sql, in: database)
    }

    private func executeFixtureSQL(_ sql: String, in database: URL) throws {
        // Only an existing activity database inside this test’s own isolated workspace.
        guard workspaces.contains(where: {
            database == $0.appSupportRoot.appendingPathComponent("activity.sqlite")
        }) else {
            XCTFail("Unrecognised UI test database")
            return
        }
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(database.path, &connection, flags, nil)
        defer { sqlite3_close(connection) }
        XCTAssertEqual(result, SQLITE_OK)
        let db = try XCTUnwrap(connection)
        let key = Array(("x'" + String(repeating: "a5", count: 32) + "'").utf8)
        XCTAssertEqual(key.withUnsafeBytes { sqlite3_key(db, $0.baseAddress, Int32($0.count)) }, SQLITE_OK)
        XCTAssertEqual(sqlite3_busy_timeout(db, 3_000), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    func testDashboardWorkBlockInsightsSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        let insightsSection = app.descendants(matching: .any)["dashboard.section.insights"]
        XCTAssertTrue(insightsSection.waitForExistence(timeout: 10))
        clickElement(insightsSection, in: app)

        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.dateControls"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["insights.workBlocks.range"].waitForExistence(timeout: 5))
        let rangePicker = app.radioGroups["insights.workBlocks.range"]
        let weekRange = rangePicker.radioButtons[
            surfaceLabel(english: "Week", simplifiedChinese: "周")
        ]
        XCTAssertTrue(weekRange.waitForExistence(timeout: 5))
        clickElement(weekRange, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { self.controlIsOn(weekRange) })
        let emptyInsights = app.staticTexts[
            surfaceLabel(
                english: "No work sessions in this period",
                simplifiedChinese: "这段时间没有工作记录"
            )
        ]
        XCTAssertTrue(emptyInsights.waitForExistence(timeout: 5))
        recordWindow(app, "52-empty-insights")
        let calendar = app.buttons["insights.workBlocks.date"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        clickElement(calendar, in: app)
        let picker = app.descendants(matching: .any)["insights.workBlocks.calendar"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntil(timeout: 5) { !picker.exists && weekRange.isHittable })
        let yearRange = rangePicker.radioButtons[
            surfaceLabel(english: "Year", simplifiedChinese: "年")
        ]
        XCTAssertTrue(yearRange.waitForExistence(timeout: 5))
        clickElement(yearRange, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { self.controlIsOn(yearRange) })
        XCTAssertTrue(emptyInsights.exists)
        XCTAssertTrue(app.buttons["insights.workBlocks.previous"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["insights.workBlocks.next"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["insights.workBlocks.today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["insights.workBlocks.refresh"].waitForExistence(timeout: 5))

        app.terminate()
    }

    func testDashboardDebugFlowSmoke() throws {
        let workspace = try makeWorkspace(language: "en")
        let app = makeApp(
            route: "dashboard",
            language: "en",
            workspace: workspace,
            resetState: true,
            showDebug: true
        )
        app.launch()

        let debugSection = app.descendants(matching: .any)["dashboard.section.debug"]
        XCTAssertTrue(debugSection.waitForExistence(timeout: 10))
        clickElement(debugSection, in: app)

        XCTAssertTrue(app.staticTexts["Diagnostics"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.debug.header"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow.header"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow.steps"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow.health"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow.range"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["dashboard.debug.flow.queue"].exists)
        XCTAssertFalse(app.staticTexts["Safe Diagnostics Path"].exists)
        XCTAssertTrue(app.staticTexts["Support Handoff"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.debug.handoff"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.debug.runtime"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.debug.maintenance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.debug.maintenanceStatus"].waitForExistence(timeout: 5))
        let clearMaintenanceQueue = app.buttons["dashboard.debug.maintenance.clearQueue"]
        XCTAssertTrue(clearMaintenanceQueue.waitForExistence(timeout: 5))
        XCTAssertFalse(clearMaintenanceQueue.isEnabled)

        app.terminate()
    }

    func testDashboardExportIntegrationsSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            dailyReviewReminderEnabled: false
        )
        app.launch()

        let integrationsSection = app.descendants(matching: .any)["dashboard.section.integrations"]
        XCTAssertTrue(integrationsSection.waitForExistence(timeout: 10))
        clickElement(integrationsSection, in: app)

        XCTAssertTrue(app.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 10))
        recordWindow(app, "16-export")
        XCTAssertTrue(
            app.windows[
                surfaceLabel(
                    english: "Chronicle — Export",
                    simplifiedChinese: "Chronicle — 导出"
                )
            ].waitForExistence(timeout: 5),
            "Export should own the main-window title"
        )
        XCTAssertTrue(app.descendants(matching: .any)["integrations.mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["integrations.refresh"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["integrations.chooseFolder"].waitForExistence(timeout: 5))
        let openIntegrationFolder = app.buttons["integrations.openFolder"]
        XCTAssertTrue(openIntegrationFolder.waitForExistence(timeout: 5))
        XCTAssertEqual(
            openIntegrationFolder.label,
            surfaceLabel(english: "Open destination folder", simplifiedChinese: "打开目标文件夹")
        )
        XCTAssertFalse(openIntegrationFolder.isEnabled)
        XCTAssertTrue(app.descendants(matching: .any)["integrations.plaintext.confirm"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["integrations.managed.copy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["integrations.history.search"].waitForExistence(timeout: 5))

        selectFormatsAndTemplates(in: app)

        XCTAssertTrue(app.descendants(matching: .any)["reports.readiness"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["reports.csv.header"].waitForExistence(timeout: 5))
        for kind in ["daily", "weekly", "csv"] {
            let picker = app.buttons["reports.readiness.choose.\(kind)"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5) && picker.isHittable, kind)
        }
        XCTAssertFalse(app.buttons["reports.chooseCsvFolder"].exists)
        recordWindow(app, "24-formats")
        let csvReplacementPolicy = app.descendants(matching: .any)["reports.csv.replaceOwnedExports"]
        let reportsScroll = app.scrollViews["reports.workspace.scroll"]
        XCTAssertTrue(reportsScroll.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(reportsScroll, to: csvReplacementPolicy, attempts: 16, deltaY: -220))
        XCTAssertTrue(csvReplacementPolicy.isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["reports.csvLastRun"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["reports.timesheetStatus"].exists)
        recordWindow(app, "35-csv")
        let replacementTitle = surfaceLabel(
            english: "Update unedited Chronicle exports",
            simplifiedChinese: "更新由 Chronicle 导出且未经编辑的文件"
        )
        XCTAssertTrue(accessibilityText(csvReplacementPolicy).contains(replacementTitle)
                      || app.staticTexts[replacementTitle].exists, csvReplacementPolicy.debugDescription)
        XCTAssertTrue(app.buttons["reports.daily.resetTemplate"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reports.weekly.resetTemplate"].waitForExistence(timeout: 5))
        // Both reset actions belong to the editors, above their corresponding previews.
        for (kind, title) in [
            ("daily", surfaceLabel(english: "# Daily Review", simplifiedChinese: "# 每日复盘")),
            ("weekly", surfaceLabel(english: "# Weekly Review", simplifiedChinese: "# 每周复盘"))
        ] {
            let template = app.textViews["reports.\(kind).template.text"]
            XCTAssertTrue(scroll(reportsScroll, to: template, attempts: 20, deltaY: -240))
            if kind == "daily" { recordWindow(app, "36-template") }
            let content = try XCTUnwrap(template.value as? String)
            XCTAssertTrue(content.contains(title), "Expected \(title) in \(content.prefix(60))")
            XCTAssertTrue(
                app.descendants(matching: .any)["reports.\(kind).templatePresets.preview"]
                    .waitForExistence(timeout: 5)
            )

            let preview = app.buttons["reports.\(kind).preview"]
            XCTAssertTrue(scroll(reportsScroll, to: preview, attempts: 16, deltaY: -200))
            XCTAssertTrue(revealControl(preview, in: reportsScroll))
            clickElement(preview, in: app)
            let document = app.descendants(matching: .any)["reports.preview.document.content"]
            XCTAssertTrue(document.waitForExistence(timeout: 12))
            let heading = document.descendants(matching: .any)
                .matching(identifier: "reports.preview.document.heading").firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            let renderedHeading = accessibilityText(heading)
            XCTAssertTrue(renderedHeading.contains(String(title.dropFirst(2))), "Rendered heading: \(renderedHeading)")
            let expectedSaveLabel = kind == "daily"
                ? surfaceLabel(english: "Save Daily Log", simplifiedChinese: "保存每日日志")
                : surfaceLabel(english: "Save Weekly Summary", simplifiedChinese: "保存每周总结")
            let save = app.buttons["reports.preview.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertEqual(save.label, expectedSaveLabel)
            XCTAssertTrue(save.isHittable && app.buttons["reports.preview.copy"].isHittable)
            let period = app.staticTexts["reports.preview.period"]
            XCTAssertTrue(period.waitForExistence(timeout: 5))
            // Compare the localized period with the actual ISO dates from the template.
            let datePattern = try NSRegularExpression(pattern: #"\b\d{4}-\d{2}-\d{2}\b"#)
            let ranges = datePattern.matches(in: renderedHeading, range: NSRange(renderedHeading.startIndex..., in: renderedHeading))
            let dates = Set(ranges.compactMap { Range($0.range, in: renderedHeading).map { String(renderedHeading[$0]) } })
            XCTAssertEqual(dates.count, kind == "weekly" ? 2 : 1, renderedHeading)
            let periodText = accessibilityText(period)
            let numbers = Set(periodText.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) })
            for date in dates {
                XCTAssertTrue(numbers.contains(try XCTUnwrap(Int(date.prefix(4)))), periodText)
                XCTAssertTrue(numbers.contains(try XCTUnwrap(Int(date.suffix(2)))), periodText)
            }
            XCTAssertFalse(periodText.contains(" ~ "), periodText)
            recordWindow(app, kind == "daily" ? "43-log-preview" : "44-week-preview")
            clickElement(app.buttons["reports.preview.close"], in: app)
            XCTAssertTrue(waitUntil(timeout: 5) { !document.exists })
        }
        XCTAssertFalse(app.descendants(matching: .any)["reports.closeout.workspace"].exists)

        let dailyNotes = app.textViews["reports.daily.notes.text"]
        XCTAssertTrue(dailyNotes.waitForExistence(timeout: 5))
        // A macOS text view may report isHittable while its center is behind
        // the fixed page header. Scroll in the gutter, outside nested editors.
        let viewport = reportsScroll.frame.insetBy(dx: 1, dy: 16)
        let gutter = reportsScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.5))
        func centerIsVisible() -> Bool {
            let frame = dailyNotes.frame
            return !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        for _ in 0..<12 {
            if centerIsVisible() { break }
            gutter.scroll(byDeltaX: 0, deltaY: dailyNotes.frame.midY < viewport.midY ? 210 : -210)
        }
        XCTAssertTrue(centerIsVisible() && dailyNotes.isHittable, "Editor \(dailyNotes.frame) outside \(viewport)")
        recordWindow(app, "37-note-editor")
        replaceText("Unsaved report note", in: dailyNotes, app: app)

        selectReviewedMarkdown(in: app)
        XCTAssertTrue(app.buttons["integrations.chooseFolder"].waitForExistence(timeout: 5))
        selectFormatsAndTemplates(in: app)
        let restoredAfterModeSwitch = app.descendants(matching: .any)["reports.daily.notes.text"]
        XCTAssertTrue(restoredAfterModeSwitch.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredAfterModeSwitch.value as? String, "Unsaved report note")

        let timelineSection = app.descendants(matching: .any)["dashboard.section.timeline"]
        XCTAssertTrue(timelineSection.waitForExistence(timeout: 5))
        clickElement(timelineSection, in: app)
        let keepEditing = app.buttons["reports.navigation.keepEditing"]
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["reports.daily.notes.text"].waitForExistence(timeout: 5))
        XCTAssertEqual(
            app.descendants(matching: .any)["reports.daily.notes.text"].value as? String,
            "Unsaved report note"
        )

        app.typeKey("w", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertEqual(
            app.descendants(matching: .any)["reports.daily.notes.text"].value as? String,
            "Unsaved report note"
        )

        app.typeKey("q", modifierFlags: [.command])
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 5))
        clickElement(keepEditing, in: app)
        XCTAssertNotEqual(app.state, .notRunning)

        app.typeKey("2", modifierFlags: [.command])
        let discardAndLeave = app.windows.buttons[
            surfaceLabel(english: "Discard Notes and Leave", simplifiedChinese: "丢弃备注并离开")
        ]
        XCTAssertTrue(discardAndLeave.waitForExistence(timeout: 5))
        clickElement(discardAndLeave, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["timeline.workBlocks.page"].waitForExistence(timeout: 10))

        app.typeKey("5", modifierFlags: [.command])
        XCTAssertTrue(app.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 5))
        selectFormatsAndTemplates(in: app)
        let clearedDraft = app.descendants(matching: .any)["reports.daily.notes.text"]
        XCTAssertTrue(clearedDraft.waitForExistence(timeout: 5))
        XCTAssertNotEqual(clearedDraft.value as? String, "Unsaved report note")

        app.terminate()
    }

    func testLegacySettingsExportRouteRedirectsToIntegrations() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settingsExport",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.windows[
                surfaceLabel(
                    english: "Chronicle — Export",
                    simplifiedChinese: "Chronicle — 导出"
                )
            ].waitForExistence(timeout: 5),
            "The restored legacy export route should update the main-window title"
        )
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.section.integrations"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["integrations.mode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["preferences.section.export"].exists)

        app.terminate()
    }

    func testReportFolderPickerPresentsSystemSheet() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settingsExport",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            useSystemPanels: true
        )
        app.launch()

        let chooseFolder = app.buttons["integrations.chooseFolder"]
        XCTAssertTrue(chooseFolder.waitForExistence(timeout: 10))
        clickElement(chooseFolder, in: app)

        let folderPicker = app.sheets.firstMatch
        XCTAssertTrue(folderPicker.waitForExistence(timeout: 5), app.debugDescription)

        app.typeKey(.escape, modifierFlags: [])
        app.terminate()
    }

    func testExportBookmarksAndLastRunStatusRestoreAcrossRelaunch() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let dailyFolder = workspace.exportRoot
            .appendingPathComponent("daily-restore-" + UUID().uuidString, isDirectory: true)
        let weeklyFolder = workspace.exportRoot
            .appendingPathComponent("weekly-restore-" + UUID().uuidString, isDirectory: true)
        let csvFolder = workspace.exportRoot
            .appendingPathComponent("csv-restore-" + UUID().uuidString, isDirectory: true)
        for folder in [dailyFolder, weeklyFolder, csvFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        let dailyFileName = "ui-restore-daily.md"
        let csvFileName = "ui-restore.csv"
        let timesheetFileName = "timesheet-ui-restore.csv"
        let dailyLegacyMessage = "Daily log saved in a stale language"
        let weeklyLegacyMessage = "Weekly export failed in a stale language"
        let csvLegacyMessage = "CSV exported in a stale language"
        let timesheetLegacyMessage = "Timesheet exported in a stale language"
        let defaultsFixture: [String: Any] = [
            "reports.dailyFolderBookmark": try v105CompatibleBookmark(for: dailyFolder),
            "reports.weeklyFolderBookmark": try v105CompatibleBookmark(for: weeklyFolder),
            "reports.csvFolderBookmark": try v105CompatibleBookmark(for: csvFolder),
            "reports.lastDailyExportAt": 1_700_000_100.0,
            "reports.lastWeeklyExportAt": 1_700_000_200.0,
            "reports.lastCsvExportAt": 1_700_000_300.0,
            "reports.lastTimesheetExportAt": 1_700_000_400.0,
            "reports.lastDailyExportFileName": dailyFileName,
            "reports.lastCsvExportFileName": csvFileName,
            "reports.lastTimesheetExportFileName": timesheetFileName,
            "reports.lastCsvExportDisposition": "saved_numbered_copy",
            "reports.lastTimesheetExportDisposition": "updated_owned_file",
            "reports.lastCsvExportPreservedConflictingFiles": true,
            "reports.lastTimesheetExportPreservedConflictingFiles": true,
            "reports.lastDailyExportMessage": dailyLegacyMessage,
            "reports.lastWeeklyExportMessage": weeklyLegacyMessage,
            "reports.lastCsvExportMessage": csvLegacyMessage,
            "reports.lastTimesheetExportMessage": timesheetLegacyMessage,
            "reports.lastDailyExportIsError": false,
            "reports.lastWeeklyExportIsError": true,
            "reports.lastCsvExportIsError": false,
            "reports.lastTimesheetExportIsError": false
        ]
        let fixtureData = try PropertyListSerialization.data(
            fromPropertyList: defaultsFixture,
            format: .binary,
            options: 0
        )

        for launchNumber in 1 ... 2 {
            let app = makeApp(
                route: "settingsExport",
                language: surfaceLanguage,
                workspace: workspace,
                resetState: launchNumber == 1,
                clearDefaultsOnTerminate: launchNumber == 2
            )
            if launchNumber == 1 {
                app.launchEnvironment["CHRONICLE_UI_TEST_DEFAULTS_FIXTURE_BASE64"] = fixtureData.base64EncodedString()
            }
            app.launch()

            XCTAssertTrue(
                app.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 10),
                "Integrations did not open on launch \(launchNumber)."
            )
            selectFormatsAndTemplates(in: app)
            if launchNumber == 1 { recordWindow(app, "38-locations") }
            assertRestoredExportState(
                in: app,
                folderBasenames: [
                    "daily": dailyFolder.lastPathComponent,
                    "weekly": weeklyFolder.lastPathComponent,
                    "csv": csvFolder.lastPathComponent
                ],
                lastRunExpectedText: [
                    "daily": dailyFileName,
                    "weekly": surfaceLabel(
                        english: "The last export failed. Try again. If it still fails, choose the folder again.",
                        simplifiedChinese: "上次导出失败。请重试，如果仍然失败，请重新选择文件夹。"
                    ),
                    "csv": surfaceLabel(
                        english: "Saved a CSV copy and kept the originals · \(csvFileName)",
                        simplifiedChinese: "CSV 已另存为副本，原文件已保留 · \(csvFileName)"
                    )
                ],
                discardedLegacyMessages: [
                    "daily": dailyLegacyMessage,
                    "weekly": weeklyLegacyMessage,
                    "csv": csvLegacyMessage
                ],
                launchNumber: launchNumber
            )

            let expectedTimesheetText = surfaceLabel(
                english: "Updated the Chronicle timesheet and kept the other files · \(timesheetFileName)",
                simplifiedChinese: "已更新 Chronicle 导出的工时表，其他文件已保留 · \(timesheetFileName)"
            )
            let restoredTimesheet = app.descendants(matching: .any)
                .matching(
                    NSPredicate(
                        format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                        "reports.timesheetStatus",
                        expectedTimesheetText,
                        expectedTimesheetText
                    )
                )
                .firstMatch
            XCTAssertTrue(
                restoredTimesheet.waitForExistence(timeout: 5),
                "Timesheet disposition did not restore on launch \(launchNumber)."
            )
            XCTAssertFalse(
                app.staticTexts
                    .matching(
                        NSPredicate(
                            format: "label CONTAINS %@ OR value CONTAINS %@",
                            timesheetLegacyMessage,
                            timesheetLegacyMessage
                        )
                    )
                    .firstMatch
                    .exists,
                "Timesheet status replayed stale localized copy on launch \(launchNumber)."
            )

            app.terminate()
            XCTAssertTrue(
                waitUntil(timeout: 5) { app.state == .notRunning },
                "Chronicle did not fully terminate after launch \(launchNumber)."
            )
        }
    }

    func testPortableArchiveFreshnessStatesStayActionableAndPrivate() throws {
        let fixtures: [(rawValue: String, english: String, chinese: String, updated: Bool)] = [
            ("checking", "Checking backup status", "正在检查备份状态", false),
            ("unavailable", "Backup status unavailable", "暂时无法比较备份状态", false),
            ("unrecorded", "No verified backup yet", "尚无已验证的备份", false),
            ("current", "No changes since backup", "备份后数据未变", false),
            ("changed", "Changes since backup", "有改动尚未备份", true),
            ("overdue", "Time for a new backup", "建议更新备份", true),
        ]

        for fixture in fixtures {
            let workspace = try makeWorkspace(language: surfaceLanguage)
            let app = makeApp(
                route: "settingsPrivacy",
                language: surfaceLanguage,
                workspace: workspace,
                resetState: true
            )
            app.launchEnvironment["CHRONICLE_UI_TEST_PORTABLE_ARCHIVE_FRESHNESS"] =
                fixture.rawValue
            app.launch()

            let preferencesScroll = app.scrollViews["preferences.page.scroll"]
            XCTAssertTrue(preferencesScroll.waitForExistence(timeout: 10))
            let freshness = app.descendants(matching: .any)[
                "privacy.portableArchive.freshness"
            ]
            XCTAssertTrue(
                scroll(preferencesScroll, to: freshness),
                "Missing freshness state \(fixture.rawValue)."
            )
            let expectedTitle = surfaceLabel(
                english: fixture.english,
                simplifiedChinese: fixture.chinese
            )
            if fixture.rawValue == "overdue" {
                recordWindow(app, "49-outdated-archive")
            }
            let freshnessText = accessibilityText(freshness)
            XCTAssertTrue(freshnessText.contains(expectedTitle))
            XCTAssertFalse(freshnessText.localizedCaseInsensitiveContains("chroniclearchive"))
            XCTAssertFalse(freshnessText.contains("/"))

            let createArchive = app.buttons["privacy.portableArchive.create"]
            XCTAssertTrue(createArchive.waitForExistence(timeout: 5))
            XCTAssertEqual(
                createArchive.label,
                fixture.updated
                    ? surfaceLabel(
                        english: "Create Updated Archive…",
                        simplifiedChinese: "创建更新后的档案…"
                    )
                    : surfaceLabel(
                        english: "Create Portable Archive…",
                        simplifiedChinese: "创建便携式档案…"
                    )
            )
            XCTAssertTrue(app.buttons["privacy.portableArchive.restore"].exists)

            app.terminate()
            XCTAssertTrue(waitUntil(timeout: 5) { app.state == .notRunning })
        }
    }

    func testPrivacyTrustSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let portableArchiveFixture = workspace.root
            .appendingPathComponent("Chronicle-Verified-2025.chroniclearchive")
        try Data("portable archive UI fixture".utf8).write(to: portableArchiveFixture)
        let app = makeApp(
            route: "settingsPrivacy",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launchEnvironment["CHRONICLE_UI_TEST_PORTABLE_ARCHIVE_PATH"] =
            portableArchiveFixture.path
        app.launchEnvironment["CHRONICLE_UI_TEST_PORTABLE_ARCHIVE_INSPECTION"] = "1"
        app.launch()

        let destination = app.buttons["preferences.section.privacy"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10) && destination.isSelected && destination.isHittable)
        XCTAssertTrue(app.staticTexts["preferences.pageHeader"].waitForExistence(timeout: 5))
        recordWindow(app, "19-privacy")
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "Current settings", simplifiedChinese: "当前设置")].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Recommended next step"].exists)
        XCTAssertFalse(app.staticTexts["Privacy status"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.next.header"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.next.reason"].exists)
        XCTAssertFalse(app.buttons["privacy.next.reviewOptions"].exists)
        XCTAssertFalse(app.buttons["privacy.next.openAccessibilitySettings"].exists)
        XCTAssertFalse(app.buttons["privacy.next.exportCounters"].exists)
        XCTAssertFalse(app.buttons["privacy.next.openLocalFolder"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.trust.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.trust.local"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.trust.optional"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.trust.review"].exists)
        let preferencesScroll = app.scrollViews["preferences.page.scroll"]
        XCTAssertTrue(preferencesScroll.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.guardrails"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.guardrails.mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.guardrails.export"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["privacy.guardrails.support"]
                .waitForExistence(timeout: 5)
        )
        let windowTitleSearch = app.textFields["privacy.windowTitles.search"]
        XCTAssertTrue(revealControl(windowTitleSearch, in: preferencesScroll))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.capture.header"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["privacy.windowTitles.editor"].exists)
        let addTitleApp = app.buttons["privacy.windowTitles.add"]
        XCTAssertTrue(revealControl(addTitleApp, in: preferencesScroll), addTitleApp.debugDescription)
        XCTAssertTrue(addTitleApp.isEnabled)
        XCTAssertTrue(windowTitleSearch.isHittable)
        replaceText("Safari", in: windowTitleSearch, app: app)
        let clearWindowTitleSearch = app.buttons["privacy.windowTitles.clearSearch"]
        XCTAssertTrue(clearWindowTitleSearch.waitForExistence(timeout: 5))
        XCTAssertEqual(
            clearWindowTitleSearch.label,
            surfaceLabel(english: "Clear search", simplifiedChinese: "清空搜索")
        )
        clickElement(clearWindowTitleSearch, in: app)
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                windowTitleSearch.value as? String == "" && !clearWindowTitleSearch.exists
            },
            "Clearing the window-title search must empty the field and remove the clear action."
        )
        XCTAssertFalse(app.descendants(matching: .any)["privacy.capture.safety"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.capture.outcome"].exists)
        let createPortableArchive = app.buttons["privacy.portableArchive.create"]
        XCTAssertTrue(scroll(preferencesScroll, to: createPortableArchive))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.storage.header"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["privacy.portableArchive.row"].exists)
        recordWindow(app, "48-backup-coverage")
        let archiveCoverage = app.descendants(matching: .any)["privacy.portableArchive.coverage"]
        XCTAssertTrue(archiveCoverage.waitForExistence(timeout: 5))
        XCTAssertTrue(accessibilityText(archiveCoverage).contains(surfaceLabel(
            english: "Settings and exported files aren’t included",
            simplifiedChinese: "不包括设置和已导出的文件"
        )))
        XCTAssertTrue(app.buttons["privacy.portableArchive.restore"].waitForExistence(timeout: 5))
        clickElement(createPortableArchive, in: app)
        XCTAssertTrue(app.secureTextFields["privacy.portableArchive.passphrase"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["privacy.portableArchive.passphraseConfirm"].waitForExistence(timeout: 5))
        let portableArchiveHeading = app.descendants(matching: .any)["privacy.portableArchive.heading"]
        XCTAssertTrue(portableArchiveHeading.waitForExistence(timeout: 5))
        XCTAssertEqual(
            displayedText(portableArchiveHeading),
            surfaceLabel(
                english: "Protect the portable archive",
                simplifiedChinese: "保护便携式档案"
            )
        )
        XCTAssertTrue(app.buttons["privacy.portableArchive.confirmCreate"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["privacy.portableArchive.confirmCreate"].isEnabled)
        recordWindow(app, "30-portable")
        let cancelPortableArchive = app.buttons["privacy.portableArchive.cancel"]
        XCTAssertTrue(cancelPortableArchive.waitForExistence(timeout: 5))
        XCTAssertEqual(
            cancelPortableArchive.label,
            surfaceLabel(english: "Cancel", simplifiedChinese: "取消")
        )
        cancelPortableArchive.tap()

        let restorePortableArchive = app.buttons["privacy.portableArchive.restore"]
        XCTAssertTrue(restorePortableArchive.waitForExistence(timeout: 5))
        clickElement(restorePortableArchive, in: app)
        let restoreHeader = app.descendants(matching: .any)[
            "privacy.portableArchive.restoreFlow.header"
        ]
        XCTAssertTrue(restoreHeader.waitForExistence(timeout: 5))
        XCTAssertEqual(
            displayedText(restoreHeader),
            surfaceLabel(
                english: "Unlock and verify the archive",
                simplifiedChinese: "解锁并验证档案"
            )
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["privacy.portableArchive.restoreFlow.source"]
                .waitForExistence(timeout: 5)
        )
        let verifyArchive = app.buttons["privacy.portableArchive.restoreFlow.verify"]
        XCTAssertTrue(verifyArchive.waitForExistence(timeout: 5))
        XCTAssertFalse(verifyArchive.isEnabled)
        let restorePassphrase = app.secureTextFields[
            "privacy.portableArchive.restoreFlow.passphrase"
        ]
        XCTAssertTrue(restorePassphrase.waitForExistence(timeout: 5))
        // A secure field must never expose the passphrase as its accessibility value.
        // Verify input via the disabled → enabled transition and the verified preview below.
        clickElement(restorePassphrase, in: app)
        enterFocusedText("correct horse battery staple", app: app)
        XCTAssertTrue(waitUntil(timeout: 5) { verifyArchive.isEnabled })
        clickElement(verifyArchive, in: app)

        let restoreSummary = app.descendants(matching: .any)[
            "privacy.portableArchive.restoreFlow.summary"
        ]
        XCTAssertTrue(restoreSummary.waitForExistence(timeout: 5))
        let sourceFileLabel = displayedText(app.descendants(matching: .any)[
            "privacy.portableArchive.restoreFlow.source.fileName"
        ])
        XCTAssertTrue(sourceFileLabel.contains("Chronicle-Verified-2025.chroniclearchive"))
        XCTAssertTrue(sourceFileLabel.contains("12.6"))
        XCTAssertTrue(
            app.buttons["privacy.portableArchive.restoreFlow.source.chooseOther"].exists
        )
        let formatSummary = app.descendants(matching: .any)[
            "privacy.portableArchive.restoreFlow.summary.format"
        ]
        XCTAssertTrue(accessibilityText(formatSummary).contains("1"), accessibilityText(formatSummary))
        let previewScroll = app.scrollViews["privacy.portableArchive.restoreFlow.scroll"]
        XCTAssertTrue(previewScroll.waitForExistence(timeout: 5))
        for field in ["created", "history"] {
            let line = app.descendants(matching: .any)["privacy.portableArchive.restoreFlow.summary.\(field)"]
            XCTAssertTrue(line.waitForExistence(timeout: 5))
            XCTAssertFalse(accessibilityText(line).trimmingCharacters(in: .whitespaces).isEmpty, field)
        }
        for (field, expected) in [("activities", "1,248"), ("workBlocks", "82"), ("reviews", "6"), ("notes", "14")] {
            let metric = app.descendants(matching: .any)["privacy.portableArchive.restoreFlow.summary.\(field)"]
            for _ in 0..<6 where !metric.exists {
                previewScroll.scroll(byDeltaX: 0, deltaY: -150)
            }
            XCTAssertTrue(metric.waitForExistence(timeout: 5), field)
            XCTAssertTrue(accessibilityText(metric).contains(expected), "\(field): \(accessibilityText(metric))")
        }
        let commitRestore = app.buttons["privacy.portableArchive.restoreFlow.commit"]
        XCTAssertTrue(commitRestore.waitForExistence(timeout: 5))
        XCTAssertFalse(commitRestore.isEnabled)
        let restoreAcknowledgement = app.checkBoxes[
            "privacy.portableArchive.restoreFlow.acknowledgement"
        ]
        XCTAssertTrue(revealControl(restoreAcknowledgement, in: previewScroll),
                      "The acknowledgement must be reachable above the fixed footer.")
        XCTAssertFalse(controlIsOn(restoreAcknowledgement))
        recordWindow(app, "39-restore")
        clickElement(restoreAcknowledgement, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { controlIsOn(restoreAcknowledgement) && commitRestore.isEnabled })
        XCTAssertEqual(
            commitRestore.label,
            surfaceLabel(
                english: "Replace Local Archive and Quit",
                simplifiedChinese: "替换本地档案并退出"
            )
        )
        app.buttons["privacy.portableArchive.restoreFlow.cancel"].tap()
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                !app.descendants(matching: .any)[
                    "privacy.portableArchive.restoreFlow"
                ].exists
            }
        )

        XCTAssertTrue(app.descendants(matching: .any)["privacy.storage.folderRow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.storage.dangerRow"].waitForExistence(timeout: 5))
        let wipeData = app.buttons["privacy.wipeData"]
        XCTAssertTrue(scroll(preferencesScroll, to: wipeData, attempts: 16, deltaY: -230))
        clickElement(wipeData, in: app)

        let createRecoveryBeforeWipe = app.buttons["privacy.wipePreparation.createArchive"]
        let continuePermanentDelete = app.buttons["privacy.wipePreparation.continue"]
        XCTAssertTrue(createRecoveryBeforeWipe.waitForExistence(timeout: 5))
        XCTAssertTrue(continuePermanentDelete.waitForExistence(timeout: 5))
        recordWindow(app, "46-backup-before-deletion")
        assertLocalDataWarning(in: app, finalConfirmation: false)
        clickElement(createRecoveryBeforeWipe, in: app)
        XCTAssertTrue(app.secureTextFields["privacy.portableArchive.passphrase"].waitForExistence(timeout: 5))
        app.buttons["privacy.portableArchive.cancel"].tap()

        clickElement(wipeData, in: app)
        XCTAssertTrue(continuePermanentDelete.waitForExistence(timeout: 5))
        clickElement(continuePermanentDelete, in: app)
        let destructiveDelete = app.buttons["privacy.wipeConfirmation.delete"]
        XCTAssertTrue(destructiveDelete.waitForExistence(timeout: 5))
        recordWindow(app, "47-confirm-deletion")
        assertLocalDataWarning(in: app, finalConfirmation: true)
        app.buttons["privacy.wipeConfirmation.cancel"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["privacy.storage.header"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["privacy.storage.resetPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.storage.resetPath.open"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.storage.resetPath.backup"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["privacy.storage.resetPath.delete"].exists)
        XCTAssertTrue(scroll(preferencesScroll, to: app.buttons["privacy.openSupport"], attempts: 12, deltaY: -190))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.sharing.header"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.sharing.actions"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["privacy.sharing.supportDestination"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["privacy.openSupport"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["privacy.createFeedbackBundle"].exists)
        XCTAssertFalse(app.staticTexts["Reviewable local files"].exists)
        XCTAssertFalse(app.staticTexts["Save a health file or create a support package, then inspect the local folder before sending anything."].exists)

        app.terminate()
    }

    func testDebugPreferencesDiagnosticsSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: "en")
        let app = makeApp(
            route: "settingsDebug",
            language: "en",
            workspace: workspace,
            resetState: true,
            showDebug: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["preferences.debug.logging"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Safe Troubleshooting Path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.debug.flow"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.debug.flow.health"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.debug.flow.logs"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.debug.flow.package"].exists)

        app.terminate()
    }

    func testSupportReadinessReportSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settingsSupport",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        let destination = app.buttons["preferences.section.support"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10) && destination.isSelected && destination.isHittable)
        XCTAssertTrue(app.staticTexts["preferences.pageHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "App Health", simplifiedChinese: "运行状况")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["support.readiness.header"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["support.identity.header"].waitForExistence(timeout: 5))
        recordWindow(app, "20-support")
        let preferencesScroll = app.scrollViews["preferences.page.scroll"]
        XCTAssertTrue(preferencesScroll.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(preferencesScroll, to: app.buttons["support.identity.checkUpdates"]))
        XCTAssertTrue(app.buttons["support.identity.openUpgradeGuide"].waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(preferencesScroll, to: app.buttons["support.identity.copySummary"], deltaY: -160))
        XCTAssertTrue(scroll(preferencesScroll, to: app.buttons["support.identity.openDataFolder"], deltaY: -160))
        XCTAssertTrue(app.descendants(matching: .any)["support.docs.header"].exists)
        XCTAssertTrue(scroll(
            preferencesScroll,
            to: app.buttons["support.feedback.createBundle"],
            deltaY: -160
        ))
        XCTAssertTrue(app.descendants(matching: .any)["support.feedback.header"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.readiness.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.readiness.path.health"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.readiness.path.data"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.readiness.path.bundle"].exists)
        XCTAssertTrue(app.buttons["support.openHealthReport"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["support.releaseSafety"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.releaseSafety.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.releaseSafety.health"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.releaseSafety.data"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.releaseSafety.release"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.current"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.source"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.checksum"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.candidate"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.install"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.health"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.updateChannel.recovery"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["support.path"].exists)
        XCTAssertFalse(app.buttons["support.path.runSelfCheck"].exists)
        XCTAssertFalse(app.buttons["support.path.openAppSupport"].exists)
        XCTAssertFalse(app.buttons["support.path.createBundle"].exists)

        app.terminate()
    }

    func testSupportHealthRouteOpensReportSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settingsSupportHealth",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        let destination = app.buttons["preferences.section.support"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10) && destination.isSelected && destination.isHittable)
        XCTAssertTrue(app.staticTexts["preferences.pageHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[surfaceLabel(english: "App Health", simplifiedChinese: "运行状况")].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["support.readiness.header"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["support.openHealthReport"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["selfCheck.page"].waitForExistence(timeout: 5))
        let closeHealth = app.buttons["selfCheck.headerClose"]
        XCTAssertTrue(closeHealth.waitForExistence(timeout: 5) && closeHealth.isHittable)
        let healthScroll = app.scrollViews["selfCheck.scroll"]
        XCTAssertTrue(scroll(healthScroll, to: app.buttons["selfCheck.actions.run"], deltaY: -160))
        XCTAssertFalse(healthScroll.frame.isEmpty)
        XCTAssertTrue(
            app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(healthScroll.frame),
            "Health Report extends outside Settings. \(healthScroll.frame) in \(app.windows.firstMatch.frame)"
        )
        recordWindow(app, "31-health")
        let repairGroupTitle = app.descendants(matching: .any)["selfCheck.actions.repair.title"]
        XCTAssertTrue(repairGroupTitle.exists)
        XCTAssertTrue(
            accessibilityText(repairGroupTitle).contains(
                surfaceLabel(english: "Check and repair", simplifiedChinese: "检查与修复")
            )
        )
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.impact"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.impact.timeline"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.impact.logs"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.impact.support"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.nextAction"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.path"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.path.run"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.path.fix"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["selfCheck.readiness.path.share"].exists)
        XCTAssertFalse(app.staticTexts["Start with the current state"].exists)
        XCTAssertTrue(revealControl(app.buttons["selfCheck.actions.copy"], in: healthScroll))
        healthScroll.scroll(byDeltaX: 0, deltaY: -440)
        XCTAssertTrue(closeHealth.isHittable, "The close button should stay visible above the results.")
        recordWindow(app, "40-results")

        app.terminate()
    }

    func testGeneralSetupSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settings",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["preferences.section.general"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.section.privacy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.section.tags"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.pageHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.readiness"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.general.startupHeader"].waitForExistence(timeout: 5))
        recordWindow(app, "18-settings")
        XCTAssertTrue(app.descendants(matching: .any)["preferences.general.captureHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.general.privacySummary"].waitForExistence(timeout: 5))
        let preferencesScroll = app.scrollViews["preferences.page.scroll"]
        XCTAssertTrue(preferencesScroll.waitForExistence(timeout: 5))
        let reviewReminder = app.descendants(matching: .any)["reports.reviewReminder.enabled"]
        XCTAssertTrue(scroll(preferencesScroll, to: reviewReminder, attempts: 18, deltaY: -210))
        XCTAssertTrue(app.descendants(matching: .any)["reports.reviewReminder"].exists)
        XCTAssertFalse(controlIsOn(reviewReminder))
        let systemNotification = app.descendants(matching: .any)["reports.reviewReminder.systemNotification"]
        XCTAssertTrue(systemNotification.waitForExistence(timeout: 5))
        XCTAssertFalse(systemNotification.isEnabled)
        XCTAssertTrue(app.datePickers["reports.reviewReminder.time"].waitForExistence(timeout: 5))

        XCTAssertTrue(scroll(preferencesScroll, to: app.buttons["preferences.general.openPrivacy"], deltaY: -200))
        let shortcutEnabled = app.descendants(matching: .any)[
            "preferences.quickCaptureShortcut.enabled.toggle"
        ]
        XCTAssertTrue(scroll(preferencesScroll, to: shortcutEnabled, attempts: 18, deltaY: -210))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.quickCaptureShortcut.header"].exists)
        recordWindow(app, "29-shortcut")
        XCTAssertTrue(controlIsOn(shortcutEnabled))
        let shortcutRecorder = app.buttons["preferences.quickCaptureShortcut.recorder"]
        XCTAssertTrue(shortcutRecorder.waitForExistence(timeout: 5))
        XCTAssertEqual(shortcutRecorder.value as? String, "⌥⌘M")
        XCTAssertTrue(app.buttons["preferences.quickCaptureShortcut.restoreDefault"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.general.languageHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["preferences.advancedTracking"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["preferences.sidebar.flowHeader"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.sidebar.guide"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.sidebar.guide.focus"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.sidebar.guide.progress"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.sidebar.guide.current"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.readiness.start"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.readiness.timeline"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.readiness.recall"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.general.windowTitleHeader"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.windowTitles.blocklistEmptyPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.advancedTracking.allowlistEmptyPath"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["preferences.captureProfiles.guidance"].exists)

        let saver = app.buttons["preferences.captureProfiles.batterySaver"]
        let defaults = app.buttons["preferences.advanced.restoreDefaults"]
        XCTAssertTrue(revealControl(saver, in: preferencesScroll))
        XCTAssertEqual(saver.label, surfaceLabel(english: "Battery Saver", simplifiedChinese: "省电"))
        clickElement(saver, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) { saver.isSelected && defaults.isEnabled })
        let idleLimit = app.descendants(matching: .any)["preferences.captureProfiles.impact.away"]
        XCTAssertTrue(revealControl(idleLimit, in: preferencesScroll))
        XCTAssertTrue(accessibilityText(idleLimit).contains(surfaceLabel(english: "7 min", simplifiedChinese: "7 分钟")))
        recordWindow(app, "41-presets")
        XCTAssertTrue(revealControl(defaults, in: preferencesScroll))
        clickElement(defaults, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.buttons["preferences.captureProfiles.balanced"].isSelected && !saver.isSelected
        })
        XCTAssertTrue(accessibilityText(idleLimit).contains(surfaceLabel(english: "5 min", simplifiedChinese: "5 分钟")))

        app.terminate()
    }

    func testOnboardingGuidedSetupSurfaceSmoke() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        // Keep one normal window open while testing the app-menu route. Closing
        // the last one intentionally turns Chronicle into a menu-bar accessory.
        let app = makeApp(
            route: "dashboard",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true
        )
        let unconfigured = try PropertyListSerialization.data(
            fromPropertyList: ["onboarding.completed": false], format: .binary, options: 0
        )
        app.launchEnvironment["CHRONICLE_UI_TEST_DEFAULTS_FIXTURE_BASE64"] = unconfigured.base64EncodedString()
        app.launch()
        let dashboard = app.buttons["dashboard.openPreferences"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 10))
        let onboardingValuePage = app.descendants(matching: .any)["onboarding.page.value"]
        let chronicleMenus = app.menuBars.menuBarItems.matching(
            NSPredicate(format: "title == %@", "Chronicle")
        )
        XCTAssertGreaterThanOrEqual(chronicleMenus.count, 2)
        let chronicleMenu = chronicleMenus.element(boundBy: chronicleMenus.count - 1)
        XCTAssertTrue(chronicleMenu.waitForExistence(timeout: 5))
        chronicleMenu.click()
        let reopenWelcome = app.menuItems[
            surfaceLabel(english: "Welcome…", simplifiedChinese: "欢迎…")
        ]
        XCTAssertTrue(reopenWelcome.waitForExistence(timeout: 5))
        reopenWelcome.click()
        XCTAssertTrue(onboardingValuePage.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntil(timeout: 5) {
            !onboardingValuePage.exists && dashboard.isHittable
        })
        chronicleMenu.click()
        XCTAssertTrue(reopenWelcome.waitForExistence(timeout: 5))
        reopenWelcome.click()
        XCTAssertTrue(onboardingValuePage.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.header"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.value.truth"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.value.flow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.value.local"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.value.blocks"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.value.review"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.rail.focus"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.skipSetup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.step.value"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.step.privacy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.step.ready"].waitForExistence(timeout: 5))
        let valueStep = app.buttons["onboarding.step.value"]
        let readyStep = app.buttons["onboarding.step.ready"]
        recordWindow(app, "01-welcome")
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .current,
            privacy: .upcoming,
            ready: .upcoming,
            selected: .value
        ))
        XCTAssertFalse(app.buttons["onboarding.step.exports"].exists)
        XCTAssertEqual(
            app.buttons["onboarding.next.value"].label,
            surfaceLabel(english: "Choose What to Record", simplifiedChinese: "选择记录内容")
        )

        clickElement(readyStep, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.page.ready"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .viewed,
            privacy: .upcoming,
            ready: .current,
            selected: .ready
        ))
        clickElement(valueStep, in: app)
        XCTAssertTrue(onboardingValuePage.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .current,
            privacy: .upcoming,
            ready: .viewed,
            selected: .value
        ))

        clickElement(app.buttons["onboarding.next.value"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.page.privacy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.appLevel"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .viewed,
            privacy: .current,
            ready: .viewed,
            selected: .privacy
        ))
        XCTAssertEqual(
            app.buttons["onboarding.privacy.appLevel"].value as? String,
            surfaceLabel(english: "Selected", simplifiedChinese: "已选择")
        )
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.allowlist"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.storageMode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.safety"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.noScreenshots"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.noIndexing"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.privacy.noNetwork"].waitForExistence(timeout: 5))
        recordWindow(app, "02-capture-choice")
        XCTAssertFalse(app.descendants(matching: .any)["onboarding.permissions.row"].exists)
        XCTAssertFalse(app.buttons["onboarding.openAccessibility"].exists)
        XCTAssertEqual(
            app.buttons["onboarding.next.privacy"].label,
            surfaceLabel(english: "Check Setup", simplifiedChinese: "检查设置")
        )

        clickElement(app.buttons["onboarding.next.privacy"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.page.ready"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.menuBar"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.time"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.capture"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.reminders"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.health"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.ready.health.run"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.ready.health.details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.ready.exportsLater"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.launchAtLogin"].waitForExistence(timeout: 5))
        recordWindow(app, "03-ready")
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .viewed,
            privacy: .viewed,
            ready: .current,
            selected: .ready
        ))
        XCTAssertTrue(
            accessibilityText(app.descendants(matching: .any)["onboarding.header"]).contains(
                surfaceLabel(english: "Check your setup", simplifiedChinese: "检查记录设置")
            )
        )
        let healthStatus = app.descendants(matching: .any)["onboarding.ready.health.status"]
        XCTAssertTrue(healthStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(accessibilityText(healthStatus).contains(surfaceLabel(english: "Not checked", simplifiedChinese: "尚未检查")))
        XCTAssertEqual(
            app.buttons["onboarding.finish"].label,
            surfaceLabel(english: "Continue Without Check", simplifiedChinese: "跳过检查并继续")
        )
        XCTAssertFalse(app.buttons["onboarding.finishSetupExports"].exists)

        clickElement(valueStep, in: app)
        XCTAssertTrue(onboardingValuePage.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .current,
            privacy: .viewed,
            ready: .viewed,
            selected: .value
        ))
        clickElement(readyStep, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.page.ready"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .viewed,
            privacy: .viewed,
            ready: .current,
            selected: .ready
        ))

        clickElement(app.buttons["onboarding.finish"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["time.page"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["onboarding.next.value"].waitForExistence(timeout: 1.5))

        app.activate()
        chronicleMenu.click()
        XCTAssertTrue(reopenWelcome.waitForExistence(timeout: 5))
        reopenWelcome.click()
        XCTAssertTrue(onboardingValuePage.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["onboarding.skipSetup"].exists)
        XCTAssertTrue(waitForOnboardingStepState(
            in: app,
            value: .current,
            privacy: .upcoming,
            ready: .upcoming,
            selected: .value
        ))
        app.typeKey(.escape, modifierFlags: [])

        app.terminate()

        try assertOnboardingHealthFixture(
            .failed,
            headerEnglish: "The check didn’t finish",
            headerChinese: "检查未完成",
            statusEnglish: "Check failed",
            statusChinese: "检查失败",
            primaryEnglish: "Continue Without Check",
            primaryChinese: "跳过检查并继续"
        )
        try assertOnboardingHealthFixture(
            .attention,
            headerEnglish: "Review warnings before you start",
            headerChinese: "开始前，请留意这些警告",
            statusEnglish: "Review warnings",
            statusChinese: "请查看警告",
            primaryEnglish: "Continue Anyway",
            primaryChinese: "仍然继续"
        )
        try assertOnboardingHealthFixture(
            .ready,
            headerEnglish: "Ready to record",
            headerChinese: "可以开始记录了",
            statusEnglish: "Ready",
            statusChinese: "已就绪",
            primaryEnglish: "Open Time Overview",
            primaryChinese: "打开时间概览",
            verifiesPendingLoginItem: true
        )
        try assertGeneralLoginItemApprovalFixture()
    }

    func testRecommendedDefaultsAlwaysShowsReadinessBeforeCompletion() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "welcome",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            onboardingHealthState: .ready
        )
        app.launch()

        let recommendedDefaults = app.buttons["onboarding.skipSetup"]
        XCTAssertTrue(recommendedDefaults.waitForExistence(timeout: 10))
        clickElement(recommendedDefaults, in: app)

        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.page.ready"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(app.descendants(matching: .any)["time.page"].exists)

        let finish = app.buttons["onboarding.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertEqual(
            finish.label,
            surfaceLabel(english: "Open Time Overview", simplifiedChinese: "打开时间概览")
        )

        clickElement(finish, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["time.page"]
                .waitForExistence(timeout: 5)
        )
        app.terminate()
    }

    private func assertOnboardingHealthFixture(
        _ fixture: OnboardingHealthFixture,
        headerEnglish: String,
        headerChinese: String,
        statusEnglish: String,
        statusChinese: String,
        primaryEnglish: String,
        primaryChinese: String,
        verifiesPendingLoginItem: Bool = false
    ) throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "welcome",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            onboardingHealthState: fixture,
            launchAtLoginStatus: verifiesPendingLoginItem ? .requiresApproval : .disabled
        )
        app.launch()

        let readyStep = app.buttons["onboarding.step.ready"]
        XCTAssertTrue(readyStep.waitForExistence(timeout: 10))
        clickElement(readyStep, in: app)

        let readyPage = app.descendants(matching: .any)["onboarding.page.ready"]
        let header = app.descendants(matching: .any)["onboarding.header"]
        let healthStatus = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ OR value == %@",
                argumentArray: Array(repeating: surfaceLabel(english: statusEnglish, simplifiedChinese: statusChinese), count: 2)
            )
        ).firstMatch
        let finish = app.buttons["onboarding.finish"]
        XCTAssertTrue(waitUntil(timeout: 10) {
            readyPage.exists &&
                accessibilityText(header).contains(
                    surfaceLabel(english: headerEnglish, simplifiedChinese: headerChinese)
                ) &&
                healthStatus.exists &&
                finish.label == surfaceLabel(english: primaryEnglish, simplifiedChinese: primaryChinese) &&
                app.buttons["onboarding.ready.health.run"].exists &&
                app.buttons["onboarding.ready.health.details"].exists &&
                !app.buttons["onboarding.ready.openRecovery"].exists &&
                !app.buttons["onboarding.ready.waiting"].exists
        })

        if verifiesPendingLoginItem {
            let launchToggle = app.descendants(matching: .any)["onboarding.launchAtLogin"]
            let openSettings = app.buttons["onboarding.launchAtLogin.openSettings"]
            let cancelRequest = app.buttons["onboarding.launchAtLogin.cancelPending"]
            XCTAssertTrue(waitUntil(timeout: 5) {
                launchToggle.exists && !launchToggle.isEnabled &&
                    String(describing: launchToggle.value ?? "") == "0" &&
                    openSettings.exists && cancelRequest.exists
            })

            clickElement(openSettings, in: app)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(readyPage.exists)
            XCTAssertTrue(cancelRequest.exists)

            clickElement(cancelRequest, in: app)
            XCTAssertTrue(waitUntil(timeout: 5) {
                launchToggle.isEnabled && String(describing: launchToggle.value ?? "") == "0" &&
                    !openSettings.exists && !cancelRequest.exists
            })
        }

        clickElement(finish, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["time.page"]
                .waitForExistence(timeout: 5)
        )
        app.terminate()
    }

    private func assertGeneralLoginItemApprovalFixture() throws {
        let workspace = try makeWorkspace(language: surfaceLanguage)
        let app = makeApp(
            route: "settings",
            language: surfaceLanguage,
            workspace: workspace,
            resetState: true,
            launchAtLoginStatus: .requiresApproval
        )
        app.launch()

        let readiness = app.descendants(matching: .any)["preferences.readiness"]
        let launchToggle = app.descendants(matching: .any)[
            "preferences.general.launchAtLogin.toggle"
        ]
        let openSettings = app.buttons["preferences.general.launchAtLogin.openSettings"]
        let cancelRequest = app.buttons["preferences.general.launchAtLogin.cancelPending"]
        let pendingNotice = app.staticTexts.matching(
            textContains(surfaceLabel(english: "Approve Chronicle in Login Items", simplifiedChinese: "请在“登录项”中批准 Chronicle"))
        ).firstMatch
        XCTAssertTrue(waitUntil(timeout: 10) {
            readiness.exists && pendingNotice.exists &&
                launchToggle.exists && !launchToggle.isEnabled &&
                String(describing: launchToggle.value ?? "") == "0" &&
                openSettings.exists && cancelRequest.exists
        })
        XCTAssertEqual(
            openSettings.label,
            surfaceLabel(english: "Open Login Items", simplifiedChinese: "打开登录项")
        )
        recordWindow(app, "26-login-approval")
        clickElement(openSettings, in: app)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(readiness.exists)
        XCTAssertTrue(cancelRequest.exists)

        clickElement(cancelRequest, in: app)
        let startup = app.descendants(matching: .any)["preferences.general.startupHeader"]
        let manualNotice = surfaceLabel(english: "Recording starts when you open Chronicle.",
                                        simplifiedChinese: "手动打开 Chronicle 后才开始记录。")
        XCTAssertTrue(waitUntil(timeout: 5) {
            startup.exists && self.accessibilityText(startup).contains(manualNotice) && !pendingNotice.exists &&
                launchToggle.isEnabled && String(describing: launchToggle.value ?? "") == "0" &&
                !openSettings.exists && !cancelRequest.exists
        })

        clickElement(launchToggle, in: app)
        XCTAssertTrue(waitUntil(timeout: 5) {
            launchToggle.isEnabled && controlIsOn(launchToggle) &&
                self.accessibilityText(startup).contains(self.surfaceLabel(
                    english: "Recording starts when you sign in to this Mac.",
                    simplifiedChinese: "登录这台 Mac 后自动开始记录。"
                ))
        })
        app.terminate()
    }

    private func runPublicBetaSmoke(
        language: String,
        appLanguageLabel: String,
        finishLabel: String,
        verifyLanguageSwitch: Bool
    ) throws {
        let workspace = try makeWorkspace(language: language)

        let onboardingApp = makeApp(
            route: nil,
            language: language,
            workspace: workspace,
            resetState: true,
            clearDefaultsOnTerminate: false
        )
        onboardingApp.launch()

        let onboardingNext = onboardingApp.buttons["onboarding.next.value"]
        XCTAssertTrue(onboardingNext.waitForExistence(timeout: 10))
        clickElement(onboardingNext, in: onboardingApp)

        XCTAssertTrue(onboardingApp.buttons["onboarding.next.privacy"].waitForExistence(timeout: 5))
        clickElement(onboardingApp.buttons["onboarding.next.privacy"], in: onboardingApp)

        let finishButton = onboardingApp.buttons["onboarding.finish"]
        XCTAssertTrue(finishButton.waitForExistence(timeout: 5))
        XCTAssertEqual(finishButton.label, finishLabel)
        clickElement(finishButton, in: onboardingApp)
        XCTAssertTrue(onboardingApp.descendants(matching: .any)["time.page"].waitForExistence(timeout: 5))
        onboardingApp.terminate()
        XCTAssertTrue(onboardingApp.wait(for: .notRunning, timeout: 5))

        let settingsApp = makeApp(
            route: "settings",
            language: language,
            workspace: workspace,
            resetState: false,
            clearDefaultsOnTerminate: false
        )
        settingsApp.launch()

        XCTAssertFalse(settingsApp.buttons["onboarding.next.value"].waitForExistence(timeout: 1.5))
        XCTAssertTrue(settingsApp.staticTexts[appLanguageLabel].waitForExistence(timeout: 10))
        XCTAssertFalse(settingsApp.descendants(matching: .any)["preferences.section.export"].exists)
        let languageControl = settingsApp.radioGroups["preferences.language"]
        XCTAssertTrue(languageControl.waitForExistence(timeout: 5))

        if verifyLanguageSwitch {
            let chineseButton = languageControl.radioButtons.element(boundBy: 1)
            XCTAssertTrue(chineseButton.waitForExistence(timeout: 5))
            clickElement(chineseButton, in: settingsApp)
            XCTAssertTrue(settingsApp.staticTexts["应用语言"].waitForExistence(timeout: 5))

            let englishButton = settingsApp.radioGroups["preferences.language"].radioButtons.element(boundBy: 0)
            XCTAssertTrue(englishButton.waitForExistence(timeout: 5))
            clickElement(englishButton, in: settingsApp)
            XCTAssertTrue(settingsApp.staticTexts["App Language"].waitForExistence(timeout: 5))
        }

        settingsApp.terminate()

        let exportApp = makeApp(
            route: "settingsExport",
            language: language,
            workspace: workspace,
            resetState: false,
            clearDefaultsOnTerminate: false
        )
        exportApp.launch()

        XCTAssertTrue(exportApp.descendants(matching: .any)["integrations.page"].waitForExistence(timeout: 10))
        XCTAssertTrue(exportApp.descendants(matching: .any)["dashboard.section.integrations"].waitForExistence(timeout: 5))
        XCTAssertTrue(exportApp.buttons["integrations.chooseFolder"].waitForExistence(timeout: 5))
        XCTAssertTrue(exportApp.descendants(matching: .any)["integrations.plaintext.confirm"].waitForExistence(timeout: 5))
        exportApp.terminate()

        let quickMarkerApp = makeApp(
            route: "quickMarker",
            language: language,
            workspace: workspace,
            resetState: false,
            clearDefaultsOnTerminate: false
        )
        quickMarkerApp.launch()

        let quickMarkerField = quickMarkerApp.textFields["quickMarker.text"]
        XCTAssertTrue(quickMarkerField.waitForExistence(timeout: 10))
        replaceText("SmokeMarker", in: quickMarkerField, app: quickMarkerApp)

        let submitButton = quickMarkerApp.buttons["quickMarker.submit"]
        XCTAssertTrue(submitButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { submitButton.isEnabled })
        clickElement(submitButton, in: quickMarkerApp)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: workspace.appSupportRoot.appendingPathComponent("activity.sqlite"),
                query: "SELECT COUNT(*) FROM Markers WHERE text = 'SmokeMarker';",
                expectedMinimum: 1,
                timeout: 15
            ),
            "Quick marker point row was not written."
        )
        quickMarkerApp.terminate()

        let intervalMarkerApp = makeApp(
            route: "quickMarker",
            language: language,
            workspace: workspace,
            resetState: false,
            clearDefaultsOnTerminate: false
        )
        intervalMarkerApp.launch()

        let modeControl = intervalMarkerApp.radioGroups["quickMarker.mode"]
        XCTAssertTrue(modeControl.waitForExistence(timeout: 5))
        let intervalButton = modeControl.radioButtons.element(boundBy: 1)
        XCTAssertTrue(intervalButton.waitForExistence(timeout: 5))
        clickElement(intervalButton, in: intervalMarkerApp)
        let actionControl = intervalMarkerApp.radioGroups["quickMarker.intervalAction"]
        XCTAssertTrue(
            actionControl.waitForExistence(timeout: 5),
            "Quick marker interval mode did not finish applying."
        )
        XCTAssertEqual(actionControl.label, language == "zh-Hans" ? "记录方式" : "How to record it")

        let intervalField = intervalMarkerApp.textFields["quickMarker.text"]
        XCTAssertTrue(intervalField.waitForExistence(timeout: 10))
        replaceText("FocusBlock", in: intervalField, app: intervalMarkerApp)
        let sessionTiming = language == "zh-Hans"
            ? "日期变更或退出 Chronicle 时，专注时段会自动结束。"
            : "Sessions end automatically when the date changes or you quit Chronicle."
        XCTAssertTrue(intervalMarkerApp.staticTexts[sessionTiming].waitForExistence(timeout: 5))
        recordWindow(intervalMarkerApp, "34-interval")
        let intervalSubmitButton = intervalMarkerApp.buttons["quickMarker.submit"]
        XCTAssertTrue(intervalSubmitButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { intervalSubmitButton.isEnabled })
        clickElement(intervalSubmitButton, in: intervalMarkerApp)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: workspace.appSupportRoot.appendingPathComponent("activity.sqlite"),
                query: "SELECT COUNT(*) FROM MarkerSpans WHERE text = 'FocusBlock' AND end_time IS NULL;",
                expectedMinimum: 1,
                timeout: 15
            ),
            "Quick marker interval start row was not written."
        )

        let stopSession = intervalMarkerApp.buttons["quickMarker.stopSession"]
        XCTAssertTrue(stopSession.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { stopSession.isEnabled })
        clickElement(stopSession, in: intervalMarkerApp)
        XCTAssertTrue(
            waitForSQLiteCount(
                database: workspace.appSupportRoot.appendingPathComponent("activity.sqlite"),
                query: "SELECT COUNT(*) FROM MarkerSpans WHERE text = 'FocusBlock' AND end_time IS NOT NULL;",
                expectedMinimum: 1,
                timeout: 15
            ),
            "Quick marker interval stop row was not written."
        )

        let closeQuickMarker = intervalMarkerApp.buttons["quickMarker.headerClose"]
        XCTAssertTrue(closeQuickMarker.waitForExistence(timeout: 5))
        clickElement(closeQuickMarker, in: intervalMarkerApp)
        intervalMarkerApp.terminate()

        let dashboardApp = makeApp(
            route: "dashboard",
            language: language,
            workspace: workspace,
            resetState: false,
            clearDefaultsOnTerminate: true
        )
        dashboardApp.launch()

        let timelineSection = dashboardApp.descendants(matching: .any)["dashboard.section.timeline"]
        XCTAssertTrue(timelineSection.waitForExistence(timeout: 10))
        clickElement(timelineSection, in: dashboardApp)
        XCTAssertTrue(dashboardApp.textFields["timeline.workBlocks.search"].waitForExistence(timeout: 10))
        let openPreferences = dashboardApp.buttons["dashboard.openPreferences"]
        XCTAssertTrue(openPreferences.waitForExistence(timeout: 5))
        clickElement(openPreferences, in: dashboardApp)
        if !dashboardApp.radioGroups["preferences.language"].waitForExistence(timeout: 2) {
            let generalSection = dashboardApp.descendants(matching: .any)["preferences.section.general"]
            XCTAssertTrue(generalSection.waitForExistence(timeout: 5))
            clickElement(generalSection, in: dashboardApp)
        }
        XCTAssertTrue(dashboardApp.radioGroups["preferences.language"].waitForExistence(timeout: 10))
        dashboardApp.terminate()
    }

    /// Keep the window for visual review alongside the accessibility assertions.
    /// The isolated test app contains only synthetic records. Never capture the desktop.
    private func recordWindow(_ app: XCUIApplication, _ step: String) {
        let window = app.windows.firstMatch
        guard window.exists, !window.frame.isEmpty else { return }
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "Chronicle-\(step)-\(surfaceLanguage)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func makeWorkspace(language: String) throws -> Workspace {
        let containerRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ChronicleUITests", isDirectory: true)
        let base = containerRoot
            .appendingPathComponent("chronicle-ui-tests-\(language)-\(UUID().uuidString)", isDirectory: true)
        let exportRoot = base.appendingPathComponent("exports", isDirectory: true)
        let appSupportRoot = base.appendingPathComponent("app-support", isDirectory: true)

        try FileManager.default.createDirectory(at: exportRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appSupportRoot, withIntermediateDirectories: true)
        workspaceRoots.append(base)

        let workspace = Workspace(
            root: base,
            exportRoot: exportRoot,
            appSupportRoot: appSupportRoot
        )
        workspaces.append(workspace)
        return workspace
    }

    private var surfaceLanguage: String {
        if let requested = ProcessInfo.processInfo.environment["CHRONICLE_UI_SMOKE_LANGUAGE"] {
            return requested == "zh-Hans" ? "zh-Hans" : "en"
        }
        if Locale.preferredLanguages.first?.hasPrefix("zh-Hans") == true {
            return "zh-Hans"
        }
        return "en"
    }

    private func surfaceLabel(english: String, simplifiedChinese: String) -> String {
        surfaceLanguage == "zh-Hans" ? simplifiedChinese : english
    }

    private func defaultsSuiteName(for workspace: Workspace) -> String {
        "com.Chronicle.Chronicle.ui-tests.\(workspace.root.lastPathComponent)"
    }

    private func v105CompatibleBookmark(for folder: URL) throws -> Data {
        do {
            // v1.0.5 was sandboxed and persisted app-scoped security bookmarks.
            return try folder.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            let cocoaError = error as NSError
            let debugDescription = cocoaError.userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
            let isKnownXCUIRunnerLimitation = Bundle.main.bundleIdentifier?.hasSuffix(".xctrunner") == true
                && cocoaError.domain == NSCocoaErrorDomain
                && cocoaError.code == CocoaError.Code.fileReadUnknown.rawValue
                && debugDescription.contains("ScopedBookmarksAgent")
            guard isKnownXCUIRunnerLimitation else {
                throw error
            }

            // Xcode's generated macOS XCUI runner is sandboxed without the app-scope
            // bookmark entitlement. Fall back only for that identified harness error:
            // this test proves cross-process defaults restoration, while focused unit
            // coverage proves exact v1.0.5 security-scoped bookmark compatibility.
            return try folder.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    private func selectFormatsAndTemplates(in app: XCUIApplication) {
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))

        let modePicker = app.descendants(matching: .any)["integrations.mode"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        if !modePicker.isHittable {
            let markdownScroll = app.scrollViews["integrations.markdown.scroll"]
            XCTAssertTrue(markdownScroll.waitForExistence(timeout: 5))
            markdownScroll.scroll(byDeltaX: 0, deltaY: 4_000)
        }
        XCTAssertTrue(modePicker.isHittable)

        let identifiedSegment = app.descendants(matching: .any)["integrations.mode.formatsTemplates"]
        if identifiedSegment.waitForExistence(timeout: 2) {
            clickElement(identifiedSegment, in: app)
        } else if modePicker.radioButtons.count > 1 {
            clickElement(modePicker.radioButtons.element(boundBy: 1), in: app)
        } else {
            let secondSegment = modePicker.buttons.element(boundBy: 1)
            XCTAssertTrue(secondSegment.waitForExistence(timeout: 2))
            clickElement(secondSegment, in: app)
        }

        XCTAssertTrue(
            app.descendants(matching: .any)["reports.readiness"].waitForExistence(timeout: 5)
        )
    }

    private func selectReviewedMarkdown(in app: XCUIApplication) {
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))

        let modePicker = app.descendants(matching: .any)["integrations.mode"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        if !modePicker.isHittable {
            let reportsScroll = app.scrollViews["reports.workspace.scroll"]
            XCTAssertTrue(reportsScroll.waitForExistence(timeout: 5))
            reportsScroll.scroll(byDeltaX: 0, deltaY: 4_000)
        }
        XCTAssertTrue(modePicker.isHittable)

        let identifiedSegment = app.descendants(matching: .any)["integrations.mode.reviewedMarkdown"]
        if identifiedSegment.waitForExistence(timeout: 2) {
            clickElement(identifiedSegment, in: app)
        } else if modePicker.radioButtons.count > 0 {
            clickElement(modePicker.radioButtons.element(boundBy: 0), in: app)
        } else {
            let firstSegment = modePicker.buttons.element(boundBy: 0)
            XCTAssertTrue(firstSegment.waitForExistence(timeout: 2))
            clickElement(firstSegment, in: app)
        }

        XCTAssertTrue(app.buttons["integrations.chooseFolder"].waitForExistence(timeout: 5))
    }

    private func assertRestoredExportState(
        in app: XCUIApplication,
        folderBasenames: [String: String],
        lastRunExpectedText: [String: String],
        discardedLegacyMessages: [String: String],
        launchNumber: Int
    ) {
        for kind in ["daily", "weekly", "csv"] {
            let tileIdentifier = "reports.readiness.\(kind)"
            let readinessTile = app.descendants(matching: .any)[tileIdentifier]
            XCTAssertTrue(
                readinessTile.waitForExistence(timeout: 5),
                "\(tileIdentifier) was missing on launch \(launchNumber)."
            )

            let folderBasename = folderBasenames[kind] ?? ""
            let restoredFolderText = app.staticTexts
                .matching(
                    NSPredicate(
                        format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                        tileIdentifier,
                        folderBasename,
                        folderBasename
                    )
                )
                .firstMatch
            XCTAssertTrue(
                restoredFolderText.waitForExistence(timeout: 5),
                "\(kind) folder bookmark did not restore \(folderBasename) on launch \(launchNumber). \(readinessTile.debugDescription)"
            )

            let lastRunIdentifier = "reports.\(kind)LastRun"
            let expectedText = lastRunExpectedText[kind] ?? ""
            let restoredLastRun = app.descendants(matching: .any)
                .matching(
                    NSPredicate(
                        format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                        lastRunIdentifier,
                        expectedText,
                        expectedText
                    )
                )
                .firstMatch
            XCTAssertTrue(
                restoredLastRun.waitForExistence(timeout: 5),
                "\(lastRunIdentifier) did not restore current-language receipt state on launch \(launchNumber)."
            )

            let discardedLegacyMessage = discardedLegacyMessages[kind] ?? ""
            let staleLastRun = app.descendants(matching: .any)
                .matching(
                    NSPredicate(
                        format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                        lastRunIdentifier,
                        discardedLegacyMessage,
                        discardedLegacyMessage
                    )
                )
                .firstMatch
            XCTAssertFalse(
                staleLastRun.exists,
                "\(lastRunIdentifier) replayed stale localized copy on launch \(launchNumber)."
            )
        }
    }

    private func cleanupTargetDefaults(for workspace: Workspace) {
        let cleanupApp = XCUIApplication()
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_MODE"] = "1"
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_RESET_STATE"] = "0"
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_LANGUAGE"] = surfaceLanguage
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_EXPORT_ROOT"] = workspace.exportRoot.path
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_APP_SUPPORT_DIR"] = workspace.appSupportRoot.path
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_DEFAULTS_SUITE"] = defaultsSuiteName(for: workspace)
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_CLEAR_DEFAULTS_ON_TERMINATE"] = "1"
        cleanupApp.launchEnvironment["CHRONICLE_UI_TEST_ROUTE"] = "popover"
        cleanupApp.launch()
        cleanupApp.activate()

        XCTAssertTrue(
            cleanupApp.wait(for: .runningForeground, timeout: 10),
            "Cleanup app did not reach the foreground for \(workspace.root.lastPathComponent)."
        )
        cleanupApp.terminate()
        XCTAssertTrue(
            waitUntil(timeout: 5) { cleanupApp.state == .notRunning },
            "Cleanup app did not terminate for \(workspace.root.lastPathComponent)."
        )
    }

    private func makeApp(
        route: String?,
        language: String,
        workspace: Workspace,
        resetState: Bool,
        dailyReviewReminderEnabled: Bool? = nil,
        showDebug: Bool = false,
        useSystemPanels: Bool = false,
        archiveStartupFailure: Bool = false,
        archiveRecoveryNotice: Bool = false,
        productionLikeRuntimeFixture: ProductionLikeRuntimeFixture? = nil,
        runtimeAnchorEpoch: Int64? = nil,
        preDefaultsStartupFailure: Bool = false,
        preDefaultsDiagnosticsURL: URL? = nil,
        preDefaultsPortableArchiveURL: URL? = nil,
        idleSuppression: String? = nil,
        onboardingHealthState: OnboardingHealthFixture? = nil,
        launchAtLoginStatus: LaunchAtLoginFixture = .disabled,
        quickMarkerUsesMinimumSize: Bool = false,
        clearDefaultsOnTerminate: Bool = true
    ) -> XCUIApplication {
        let app = XCUIApplication()
        // A different test's visible windows are never part of the new fixture.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO"]
        // Exercise both appearances without changing the Mac’s global settings.
        app.launchEnvironment["CHRONICLE_UI_TEST_APPEARANCE"] = language == "en" ? "dark" : "light"
        let defaultsSuiteName = defaultsSuiteName(for: workspace)
        app.launchEnvironment["CHRONICLE_UI_TEST_MODE"] = "1"
        app.launchEnvironment["CHRONICLE_UI_TEST_RESET_STATE"] = resetState ? "1" : "0"
        app.launchEnvironment["CHRONICLE_UI_TEST_LANGUAGE"] = language
        app.launchEnvironment["CHRONICLE_UI_TEST_EXPORT_ROOT"] = workspace.exportRoot.path
        app.launchEnvironment["CHRONICLE_UI_TEST_APP_SUPPORT_DIR"] = workspace.appSupportRoot.path
        app.launchEnvironment["CHRONICLE_UI_TEST_DEFAULTS_SUITE"] = defaultsSuiteName
        app.launchEnvironment["CHRONICLE_UI_TEST_CLEAR_DEFAULTS_ON_TERMINATE"] = clearDefaultsOnTerminate ? "1" : "0"
        app.launchEnvironment["CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS"] = launchAtLoginStatus.rawValue
        if showDebug {
            app.launchEnvironment["CHRONICLE_SHOW_DEBUG"] = "1"
        }
        if useSystemPanels {
            app.launchEnvironment["CHRONICLE_UI_TEST_USE_SYSTEM_PANELS"] = "1"
        }
        if archiveStartupFailure {
            app.launchEnvironment["CHRONICLE_UI_TEST_ARCHIVE_STARTUP_FAILURE"] = "1"
        }
        if archiveRecoveryNotice {
            app.launchEnvironment["CHRONICLE_UI_TEST_ARCHIVE_RECOVERY_NOTICE"] = "1"
        }
        if let productionLikeRuntimeFixture {
            precondition(
                !productionLikeRuntimeFixture.requiresAnchor || runtimeAnchorEpoch != nil,
                "A production-like capture fixture requires an explicit event anchor."
            )
            app.launchEnvironment["CHRONICLE_UI_TEST_RUNTIME_FIXTURE"] =
                productionLikeRuntimeFixture.rawValue
            if let runtimeAnchorEpoch {
                app.launchEnvironment["CHRONICLE_UI_TEST_RUNTIME_ANCHOR_EPOCH"] =
                    "\(runtimeAnchorEpoch)"
            }
        }
        if preDefaultsStartupFailure {
            precondition(
                productionLikeRuntimeFixture != nil,
                "The pre-Defaults startup failure requires a production-like runtime fixture."
            )
            precondition(
                useSystemPanels
                    || (preDefaultsDiagnosticsURL != nil
                        && preDefaultsPortableArchiveURL != nil),
                "Direct pre-Defaults recovery requires both workspace-bound URLs."
            )
            app.launchEnvironment["CHRONICLE_UI_TEST_PREDEFAULTS_STARTUP_FAILURE"] = "1"
        }
        if let preDefaultsDiagnosticsURL {
            precondition(
                preDefaultsStartupFailure,
                "A pre-Defaults diagnostics URL requires the startup-failure fixture."
            )
            app.launchEnvironment["CHRONICLE_UI_TEST_PREDEFAULTS_DIAGNOSTICS_PATH"] =
                preDefaultsDiagnosticsURL.path
        }
        if let preDefaultsPortableArchiveURL {
            precondition(
                preDefaultsStartupFailure,
                "A pre-Defaults portable archive URL requires the startup-failure fixture."
            )
            app.launchEnvironment["CHRONICLE_UI_TEST_PREDEFAULTS_PORTABLE_ARCHIVE_PATH"] =
                preDefaultsPortableArchiveURL.path
        }
        if let idleSuppression {
            app.launchEnvironment["CHRONICLE_UI_TEST_IDLE_SUPPRESSION"] = idleSuppression
        }
        if let onboardingHealthState {
            app.launchEnvironment["CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE"] = onboardingHealthState.rawValue
        }
        if quickMarkerUsesMinimumSize {
            app.launchEnvironment["CHRONICLE_UI_TEST_QUICK_MARKER_MINIMUM_SIZE"] = "1"
        }
        if let dailyReviewReminderEnabled {
            app.launchEnvironment["CHRONICLE_UI_TEST_DAILY_REVIEW_REMINDER_ENABLED"] = dailyReviewReminderEnabled ? "1" : "0"
        }
        if let route {
            app.launchEnvironment["CHRONICLE_UI_TEST_ROUTE"] = route
        }
        launchedApps.append(app)
        defaultsSuiteNames.insert(defaultsSuiteName)
        return app
    }

    private func replaceText(_ text: String, in element: XCUIElement, app: XCUIApplication) {
        clickElement(element, in: app)
        ensureForeground(app)
        app.typeKey("a", modifierFlags: .command)
        if element.elementType == .textView {
            // A TextEditor accepts literal tabs as part of the document.
            app.typeText(text)
        } else {
            enterFocusedText(text, app: app)
        }
        let settled = waitUntil(timeout: 5) {
            String(describing: element.value ?? "") == text
        }
        let actualValue = String(describing: element.value ?? "")
        XCTAssertTrue(
            settled,
            "Text entry did not settle to the expected value. Expected \(text.debugDescription), got \(actualValue.debugDescription)."
        )
    }

    // Exercise the responder chain without touching a developer's general pasteboard.
    private func enterFocusedText(_ text: String, app: XCUIApplication) {
        ensureForeground(app)
        app.typeText(text)
        app.typeKey(.tab, modifierFlags: [])
    }

    private func hasKeyboardFocus(_ element: XCUIElement) -> Bool {
        element.value(forKey: "hasKeyboardFocus") as? Bool == true
    }

    // On macOS an offscreen control behind a sheet's fixed footer may report
    // isHittable. Keep its center in the actual viewport before interacting.
    private func revealControl(_ element: XCUIElement, in scrollView: XCUIElement) -> Bool {
        for _ in 0..<8 {
            guard element.exists else {
                scrollView.scroll(byDeltaX: 0, deltaY: -150)
                continue
            }
            let viewport = scrollView.frame.insetBy(dx: 2, dy: 12)
            let frame = element.frame
            if !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                // Wait for hit testing to settle without scrolling a visible row away.
                return waitUntil(timeout: 6) { element.isHittable }
            }
            scrollView.scroll(byDeltaX: 0, deltaY: frame.midY < viewport.midY ? 150 : -150)
        }
        return false
    }

    private func scroll(
        _ scrollView: XCUIElement,
        to element: XCUIElement,
        attempts: Int = 8,
        deltaY: CGFloat = -500
    ) -> Bool {
        for _ in 0..<attempts {
            if element.exists && element.isHittable { return true }
            scrollView.scroll(byDeltaX: 0, deltaY: deltaY)
        }
        return element.exists && element.isHittable
    }

    // macOS exposes AXValue as either an NSNumber or a string, depending on the control.
    private func controlIsOn(_ element: XCUIElement) -> Bool {
        if let number = element.value as? NSNumber { return number.boolValue }
        if let value = element.value as? String { return value == "1" || value == "true" }
        return element.isSelected
    }

    private func assertLocalDataWarning(
        in app: XCUIApplication,
        finalConfirmation: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let consequence = surfaceLabel(
            english: "won’t be able to restore from a copy of the data folder",
            simplifiedChinese: "无法从数据文件夹的副本恢复记录"
        )
        let warning = app.staticTexts.matching(textContains(consequence)).firstMatch
        guard warning.waitForExistence(timeout: 5) else {
            return XCTFail("Missing recovery warning: \(consequence)", file: file, line: line)
        }
        let message = accessibilityText(warning)
        var required = [
            surfaceLabel(english: "archive key", simplifiedChinese: "档案密钥"),
            surfaceLabel(english: "Keychain", simplifiedChinese: "钥匙串"),
            surfaceLabel(english: "verified portable archive", simplifiedChinese: "经过验证的便携式档案")
        ]
        if finalConfirmation {
            required.append(surfaceLabel(english: "permanent data loss", simplifiedChinese: "数据永久丢失"))
            required.append(surfaceLabel(
                english: "Exported files, macOS permissions and login items will remain",
                simplifiedChinese: "已导出的文件、macOS 权限和登录项会保留"
            ))
        } else {
            required.append(surfaceLabel(english: "create one now", simplifiedChinese: "请先创建一份"))
        }
        for phrase in required {
            XCTAssertTrue(message.contains(phrase), "Missing warning: \(phrase)", file: file, line: line)
        }
    }

    private func textContains(_ text: String) -> NSPredicate {
        NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
    }

    private func displayedText(_ element: XCUIElement) -> String {
        element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    private func accessibilityText(_ element: XCUIElement) -> String {
        [element.label, element.title, element.value as? String]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    private func waitForSQLiteCount(
        database: URL,
        query: String,
        expectedMinimum: Int,
        timeout: TimeInterval
    ) -> Bool {
        waitUntil(timeout: timeout) {
            (sqliteInteger(database: database, query: query) ?? 0) >= expectedMinimum
        }
    }

    private func sqliteInteger(database: URL, query: String) -> Int? {
        guard FileManager.default.fileExists(atPath: database.path) else {
            return nil
        }

        var connection: OpaquePointer?
        let openResult = sqlite3_open_v2(
            database.path,
            &connection,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openResult == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            return nil
        }
        defer { sqlite3_close(connection) }

        // UI-test databases use AppRuntime's DEBUG-only deterministic 256-bit key.
        // Pass the same SQLCipher raw-key literal that the app uses so these
        // persistence assertions exercise the encrypted archive rather than a
        // parallel plaintext fixture.
        let keyLiteral = Array(("x'" + String(repeating: "a5", count: 32) + "'").utf8)
        let keyResult = keyLiteral.withUnsafeBytes { buffer in
            sqlite3_key(connection, buffer.baseAddress, Int32(buffer.count))
        }
        guard keyResult == SQLITE_OK else {
            return nil
        }
        sqlite3_busy_timeout(connection, 1_000)

        guard sqlite3_exec(connection, "PRAGMA query_only=ON;", nil, nil, nil) == SQLITE_OK else {
            return nil
        }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            return nil
        }

        let value = sqlite3_column_int64(statement, 0)
        guard value >= Int64(Int.min), value <= Int64(Int.max) else {
            return nil
        }
        return Int(value)
    }

    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func waitForOnboardingStepState(
        in app: XCUIApplication,
        value: OnboardingStepProgress,
        privacy: OnboardingStepProgress,
        ready: OnboardingStepProgress,
        selected: OnboardingStepID,
        timeout: TimeInterval = 5
    ) -> Bool {
        let expectations: [(OnboardingStepID, OnboardingStepProgress)] = [
            (.value, value),
            (.privacy, privacy),
            (.ready, ready)
        ]
        let matches = waitUntil(timeout: timeout) {
            expectations.allSatisfy { expectation in
                let (step, progress) = expectation
                let element = app.buttons["onboarding.step.\(step.rawValue)"]
                return element.exists &&
                    element.value as? String == onboardingStepProgressLabel(progress) &&
                    element.isSelected == (step == selected)
            }
        }
        if !matches {
            for (step, _) in expectations {
                let button = app.buttons["onboarding.step.\(step.rawValue)"]
                if button.exists {
                    print("Welcome \(step.rawValue): \(accessibilityText(button)) selected=\(button.isSelected)")
                }
            }
        }
        return matches
    }

    private func onboardingStepProgressLabel(_ progress: OnboardingStepProgress) -> String {
        switch progress {
        case .current:
            surfaceLabel(english: "Current step", simplifiedChinese: "当前步骤")
        case .viewed:
            surfaceLabel(english: "Viewed", simplifiedChinese: "已查看")
        case .upcoming:
            surfaceLabel(english: "Upcoming", simplifiedChinese: "尚未开始")
        }
    }

    private func ensureForeground(_ app: XCUIApplication) {
        if app.state != .runningForeground {
            app.activate()
        }
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 5),
            "Chronicle did not become the foreground application before interaction."
        )
    }

    private func assertPortableArchiveRecoveryRoute(
        in app: XCUIApplication,
        entry: XCUIElement
    ) {
        clickElement(entry, in: app)

        let archivePicker = app.sheets.firstMatch
        XCTAssertTrue(
            archivePicker.waitForExistence(timeout: 10),
            "The recovery route did not present the portable-archive file picker."
        )
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(
            waitUntil(timeout: 5) { !archivePicker.exists },
            "The portable-archive file picker did not close after cancellation."
        )

        XCTAssertTrue(
            app.descendants(matching: .any)["preferences.section.privacy"]
                .waitForExistence(timeout: 5),
            "The recovery route did not open Preferences > Privacy."
        )
        let createArchive = app.buttons["privacy.portableArchive.create"]
        let restoreArchive = app.buttons["privacy.portableArchive.restore"]
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                createArchive.exists && restoreArchive.exists && restoreArchive.isEnabled
            }
        )
        XCTAssertFalse(
            createArchive.isEnabled,
            "Creating a portable archive must stay disabled while the live archive is unavailable."
        )
        XCTAssertTrue(
            restoreArchive.isEnabled,
            "Restoring a portable archive must remain available during archive recovery."
        )
    }

    private func clickElement(_ element: XCUIElement, in app: XCUIApplication) {
        ensureForeground(app)
        XCTAssertTrue(
            element.waitForExistence(timeout: 5),
            "The requested Chronicle control did not exist before interaction."
        )
        ensureForeground(app)
        element.click()
    }
}
