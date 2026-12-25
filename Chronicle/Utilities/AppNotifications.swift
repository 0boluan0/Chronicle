//
//  AppNotifications.swift
//  Chronicle
//
//  Created by Chronicle on 2026/02/16.
//

import Foundation
import UserNotifications

extension Notification.Name {
    static let chronicleRequestOpenPopover = Notification.Name("ChronicleRequestOpenPopover")
    static let chronicleTaggingSetupDidChange = Notification.Name("ChronicleTaggingSetupDidChange")
    static let chronicleDailyReviewNotificationFailure = Notification.Name("ChronicleDailyReviewNotificationFailure")
}

enum DailyReviewNotificationAuthorizationState: Equatable {
    case available
    case denied
    case notDetermined
    case unavailable
}

enum DailyReviewNotificationFailureReason: Equatable {
    case permissionDenied
    case authorizationFailed
    case deliveryFailed
}

/// Coordinates the asynchronous inbox and notification callbacks used by the daily review
/// reminder. App activation and the minute timer can evaluate the reminder at the same time, so
/// only the newest inbox result may update visible state and only one notification may be in
/// flight. Keeping the ordering rules in a value type makes the race behavior deterministic and
/// testable without presenting a system notification.
struct DailyReviewReminderDispatchState {
    struct NotificationClaim: Equatable {
        fileprivate let identifier: UInt64
        let dayKey: String
        fileprivate let evaluationIdentifier: UInt64
    }

    private(set) var latestEvaluationIdentifier: UInt64 = 0
    private var nextNotificationIdentifier: UInt64 = 0
    private var notificationClaim: NotificationClaim?
    private var notificationSubmissionStarted = false

    mutating func beginEvaluation() -> UInt64 {
        latestEvaluationIdentifier &+= 1
        return latestEvaluationIdentifier
    }

    func isCurrentEvaluation(_ identifier: UInt64) -> Bool {
        identifier == latestEvaluationIdentifier
    }

    mutating func claimNotification(
        for dayKey: String,
        evaluationIdentifier: UInt64,
        lastNotifiedDayKey: String?
    ) -> NotificationClaim? {
        guard isCurrentEvaluation(evaluationIdentifier),
              lastNotifiedDayKey != dayKey else {
            return nil
        }
        if let notificationClaim {
            if notificationSubmissionStarted ||
                isCurrentEvaluation(notificationClaim.evaluationIdentifier) {
                return nil
            }
        }
        nextNotificationIdentifier &+= 1
        let claim = NotificationClaim(
            identifier: nextNotificationIdentifier,
            dayKey: dayKey,
            evaluationIdentifier: evaluationIdentifier
        )
        notificationClaim = claim
        notificationSubmissionStarted = false
        return claim
    }

    func canSubmitNotification(_ claim: NotificationClaim) -> Bool {
        notificationClaim == claim && isCurrentEvaluation(claim.evaluationIdentifier)
    }

    mutating func beginNotificationSubmission(_ claim: NotificationClaim) -> Bool {
        guard canSubmitNotification(claim), !notificationSubmissionStarted else {
            return false
        }
        notificationSubmissionStarted = true
        return true
    }

    mutating func finishNotification(_ claim: NotificationClaim) {
        guard notificationClaim == claim else { return }
        notificationClaim = nil
        notificationSubmissionStarted = false
    }
}

final class DailyReviewReminderNotificationService {
    static let shared = DailyReviewReminderNotificationService()

    private let center = UNUserNotificationCenter.current()
    private let appState = AppState.shared
    private let defaults = AppRuntime.configuredDefaults()
    private var dispatchState = DailyReviewReminderDispatchState()

    private init() {}

    func authorizationState(completion: @escaping (DailyReviewNotificationAuthorizationState) -> Void) {
        guard !AppRuntime.disablesSystemPrompts else {
            DispatchQueue.main.async { completion(.unavailable) }
            return
        }
        center.getNotificationSettings { settings in
            let state = Self.authorizationState(for: settings.authorizationStatus)
            DispatchQueue.main.async { completion(state) }
        }
    }

    func requestAuthorization(completion: ((Bool, Error?) -> Void)? = nil) {
        let finish: (Bool, Error?) -> Void = { granted, error in
            guard let completion else { return }
            DispatchQueue.main.async {
                completion(granted, error)
            }
        }

        guard !AppRuntime.disablesSystemPrompts else {
            finish(false, nil)
            return
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                finish(true, nil)
            case .denied:
                finish(false, nil)
            case .notDetermined:
                self.center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    finish(granted, error)
                }
            @unknown default:
                finish(false, nil)
            }
        }
    }

    static func authorizationState(for status: UNAuthorizationStatus) -> DailyReviewNotificationAuthorizationState {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .available
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unavailable
        }
    }

    func maybeSendReminder(now: Date = Date()) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.maybeSendReminder(now: now)
            }
            return
        }

        let evaluationIdentifier = dispatchState.beginEvaluation()
        let current = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (current.hour ?? 0) * 60 + (current.minute ?? 0)
        guard appState.dailyReviewReminderEnabled,
              nowMinutes >= appState.dailyReviewReminderTimeMinutes,
              appState.archiveReady else {
            setReminderDue(false)
            return
        }

        DatabaseService.shared.fetchReviewInbox(now: now) { [weak self] result in
            guard let self else { return }
            DispatchQueue.main.async {
                guard self.dispatchState.isCurrentEvaluation(evaluationIdentifier) else {
                    return
                }
                guard case .success(let inbox) = result else {
                    self.appState.dailyReviewReminderDue = false
                    return
                }
                let reminderDue = Self.shouldShowReminder(
                    enabled: self.appState.dailyReviewReminderEnabled,
                    nowMinutes: nowMinutes,
                    scheduledMinutes: self.appState.dailyReviewReminderTimeMinutes,
                    hasPendingReview: !inbox.isEmpty
                )
                self.appState.dailyReviewReminderDue = reminderDue
                guard reminderDue else { return }
                self.sendSystemNotificationIfNeeded(
                    now: now,
                    evaluationIdentifier: evaluationIdentifier
                )
            }
        }
    }

    static func shouldShowReminder(
        enabled: Bool,
        nowMinutes: Int,
        scheduledMinutes: Int,
        hasPendingReview: Bool
    ) -> Bool {
        enabled && nowMinutes >= scheduledMinutes && hasPendingReview
    }

    private func setReminderDue(_ isDue: Bool) {
        if Thread.isMainThread {
            appState.dailyReviewReminderDue = isDue
        } else {
            DispatchQueue.main.async {
                self.appState.dailyReviewReminderDue = isDue
            }
        }
    }

    private func sendSystemNotificationIfNeeded(
        now: Date,
        evaluationIdentifier: UInt64
    ) {
        guard !AppRuntime.disablesSystemPrompts else { return }
        guard appState.dailyReviewSystemNotificationEnabled else { return }

        let dayKey = ReportService.dayKey(for: now)
        guard let notificationClaim = dispatchState.claimNotification(
            for: dayKey,
            evaluationIdentifier: evaluationIdentifier,
            lastNotifiedDayKey: defaults.string(forKey: Self.lastNotifiedDayKey)
        ) else { return }

        requestAuthorization { granted, authorizationError in
            guard self.appState.dailyReviewSystemNotificationEnabled,
                  self.dispatchState.canSubmitNotification(notificationClaim) else {
                self.dispatchState.finishNotification(notificationClaim)
                return
            }
            if let authorizationError {
                self.dispatchState.finishNotification(notificationClaim)
                AppLogger.log(
                    "Daily review notification authorization failed: \(UserFacingErrorMessage.technicalDescription(for: authorizationError))",
                    category: "app"
                )
                self.disableSystemNotifications(reason: .authorizationFailed)
                return
            }
            guard granted else {
                self.dispatchState.finishNotification(notificationClaim)
                self.disableSystemNotifications(reason: .permissionDenied)
                return
            }
            guard self.dispatchState.beginNotificationSubmission(notificationClaim) else {
                self.dispatchState.finishNotification(notificationClaim)
                return
            }

            let content = UNMutableNotificationContent()
            content.title = L("daily_review.notification.title")
            content.body = L("daily_review.notification.body")
            content.sound = .default
            content.userInfo = [Self.routeUserInfoKey: Self.dailyReviewRouteValue]

            let request = UNNotificationRequest(
                identifier: "chronicle-daily-review-\(dayKey)",
                content: content,
                trigger: nil
            )
            self.center.add(request) { error in
                DispatchQueue.main.async {
                    self.dispatchState.finishNotification(notificationClaim)
                    if let error {
                        AppLogger.log(
                            "Daily review notification delivery failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                            category: "app"
                        )
                        self.disableSystemNotifications(reason: .deliveryFailed)
                        return
                    }
                    self.defaults.set(dayKey, forKey: Self.lastNotifiedDayKey)
                    TelemetryService.shared.increment("daily_review_notification_sent")
                }
            }
        }
    }

    private func disableSystemNotifications(reason: DailyReviewNotificationFailureReason) {
        DispatchQueue.main.async {
            self.appState.dailyReviewSystemNotificationEnabled = false
            NotificationCenter.default.post(
                name: .chronicleDailyReviewNotificationFailure,
                object: reason
            )
        }
    }

    static let routeUserInfoKey = "chronicleRoute"
    static let dailyReviewRouteValue = "dailyReview"
    private static let lastNotifiedDayKey = "notifications.dailyReview.lastNotifiedDay"
}
