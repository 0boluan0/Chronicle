import Foundation

nonisolated enum ReportSecurityScopeState: Equatable {
    case notRequired
    case acquired
}

nonisolated struct ReportFolderAccessMetadata: Equatable {
    let url: URL
    let bookmarkWasStale: Bool
    let securityScopeState: ReportSecurityScopeState
    let refreshedBookmarkData: Data?
}

nonisolated struct ReportFolderAccessResult<Value> {
    let value: Value
    let metadata: ReportFolderAccessMetadata
}

nonisolated enum ReportFolderAccessError: Error, Equatable {
    case resolutionFailed(String)
    case securityScopeDenied(url: URL, bookmarkWasStale: Bool)
    case refreshFailed(url: URL, bookmarkWasStale: Bool, message: String)

    var resolvedURL: URL? {
        switch self {
        case .resolutionFailed:
            return nil
        case .securityScopeDenied(let url, _), .refreshFailed(let url, _, _):
            return url
        }
    }

    var bookmarkWasStale: Bool? {
        switch self {
        case .resolutionFailed:
            return nil
        case .securityScopeDenied(_, let stale), .refreshFailed(_, let stale, _):
            return stale
        }
    }

    var technicalMessage: String {
        switch self {
        case .resolutionFailed(let message), .refreshFailed(_, _, let message):
            return message
        case .securityScopeDenied:
            return "Security-scoped access was denied."
        }
    }
}

/// Keeps report-folder bookmark handling in one ordered path:
/// resolve, acquire security scope when required, refresh stale data while the
/// scope is active, run the caller's operation, then release the scope.
nonisolated struct ReportFolderAccessCoordinator {
    struct Resolution {
        let url: URL
        let isStale: Bool
    }

    typealias BookmarkResolver = (_ bookmarkData: Data, _ sandboxed: Bool) throws -> Resolution
    typealias BookmarkRefresher = (_ url: URL, _ sandboxed: Bool) throws -> Data
    typealias SecurityScopeStarter = (URL) -> Bool
    typealias SecurityScopeStopper = (URL) -> Void

    static let live = ReportFolderAccessCoordinator(
        bookmarkResolver: { data, sandboxed in
            var stale = false
            let options: URL.BookmarkResolutionOptions = sandboxed
                ? [.withSecurityScope, .withoutUI]
                : [.withoutUI]
            let url = try URL(
                resolvingBookmarkData: data,
                options: options,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            return Resolution(url: url, isStale: stale)
        },
        bookmarkRefresher: { url, sandboxed in
            let options: URL.BookmarkCreationOptions = sandboxed ? [.withSecurityScope] : []
            return try url.bookmarkData(
                options: options,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        },
        securityScopeStarter: { $0.startAccessingSecurityScopedResource() },
        securityScopeStopper: { $0.stopAccessingSecurityScopedResource() }
    )

    private let bookmarkResolver: BookmarkResolver
    private let bookmarkRefresher: BookmarkRefresher
    private let securityScopeStarter: SecurityScopeStarter
    private let securityScopeStopper: SecurityScopeStopper

    init(
        bookmarkResolver: @escaping BookmarkResolver,
        bookmarkRefresher: @escaping BookmarkRefresher,
        securityScopeStarter: @escaping SecurityScopeStarter,
        securityScopeStopper: @escaping SecurityScopeStopper
    ) {
        self.bookmarkResolver = bookmarkResolver
        self.bookmarkRefresher = bookmarkRefresher
        self.securityScopeStarter = securityScopeStarter
        self.securityScopeStopper = securityScopeStopper
    }

    func withAccess<Value>(
        bookmarkData: Data,
        sandboxed: Bool,
        _ body: (URL, ReportFolderAccessMetadata) throws -> Value
    ) throws -> ReportFolderAccessResult<Value> {
        let resolution: Resolution
        do {
            resolution = try bookmarkResolver(bookmarkData, sandboxed)
        } catch {
            throw ReportFolderAccessError.resolutionFailed(
                Self.technicalMessage(for: error)
            )
        }

        let securityScopeState: ReportSecurityScopeState
        if sandboxed {
            guard securityScopeStarter(resolution.url) else {
                throw ReportFolderAccessError.securityScopeDenied(
                    url: resolution.url,
                    bookmarkWasStale: resolution.isStale
                )
            }
            securityScopeState = .acquired
        } else {
            securityScopeState = .notRequired
        }

        defer {
            if securityScopeState == .acquired {
                securityScopeStopper(resolution.url)
            }
        }

        let refreshedBookmarkData: Data?
        if resolution.isStale {
            do {
                refreshedBookmarkData = try bookmarkRefresher(resolution.url, sandboxed)
            } catch {
                throw ReportFolderAccessError.refreshFailed(
                    url: resolution.url,
                    bookmarkWasStale: true,
                    message: Self.technicalMessage(for: error)
                )
            }
        } else {
            refreshedBookmarkData = nil
        }

        let metadata = ReportFolderAccessMetadata(
            url: resolution.url,
            bookmarkWasStale: resolution.isStale,
            securityScopeState: securityScopeState,
            refreshedBookmarkData: refreshedBookmarkData
        )
        return ReportFolderAccessResult(
            value: try body(resolution.url, metadata),
            metadata: metadata
        )
    }

    private static func technicalMessage(for error: Error) -> String {
        let description = (error as NSError).localizedDescription
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? String(reflecting: error) : description
    }
}

nonisolated enum ReportDestinationHealthStatus: String, Equatable {
    case notConfigured = "not_configured"
    case notChecked = "not_checked"
    case ready
    case resolutionFailed = "resolution_failed"
    case permissionDenied = "permission_denied"
    case refreshFailed = "refresh_failed"
    case unreachable
    case notDirectory = "not_directory"
    case notWritable = "not_writable"
    case verificationFailed = "verification_failed"
}

nonisolated struct ReportDestinationHealthResult: Equatable {
    let status: ReportDestinationHealthStatus
    let bookmarkWasStale: Bool?
    let refreshedBookmarkData: Data?

    static let notConfigured = ReportDestinationHealthResult(
        status: .notConfigured,
        bookmarkWasStale: nil,
        refreshedBookmarkData: nil
    )

    func replacingStatus(_ status: ReportDestinationHealthStatus) -> Self {
        Self(
            status: status,
            bookmarkWasStale: bookmarkWasStale,
            refreshedBookmarkData: nil
        )
    }
}

nonisolated struct ReportDestinationResourceValues: Equatable {
    let isDirectory: Bool?
    let isWritable: Bool?
    let volumeIsReadOnly: Bool?
}

/// A read-only destination probe. It intentionally never creates a file or
/// directory; a green result describes only reachability and current resource
/// metadata observed during this check.
nonisolated struct ReportDestinationHealthProbe {
    typealias ReachabilityChecker = (URL) throws -> Bool
    typealias ResourceValuesProvider = (URL) throws -> ReportDestinationResourceValues

    static let live = ReportDestinationHealthProbe(
        accessCoordinator: .live,
        reachabilityChecker: { try $0.checkResourceIsReachable() },
        resourceValuesProvider: { url in
            let values = try url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isWritableKey,
                .volumeIsReadOnlyKey
            ])
            return ReportDestinationResourceValues(
                isDirectory: values.isDirectory,
                isWritable: values.isWritable,
                volumeIsReadOnly: values.volumeIsReadOnly
            )
        }
    )

    private let accessCoordinator: ReportFolderAccessCoordinator
    private let reachabilityChecker: ReachabilityChecker
    private let resourceValuesProvider: ResourceValuesProvider

    init(
        accessCoordinator: ReportFolderAccessCoordinator,
        reachabilityChecker: @escaping ReachabilityChecker,
        resourceValuesProvider: @escaping ResourceValuesProvider
    ) {
        self.accessCoordinator = accessCoordinator
        self.reachabilityChecker = reachabilityChecker
        self.resourceValuesProvider = resourceValuesProvider
    }

    func check(bookmarkData: Data?, sandboxed: Bool) -> ReportDestinationHealthResult {
        guard let bookmarkData else { return .notConfigured }

        do {
            let access = try accessCoordinator.withAccess(
                bookmarkData: bookmarkData,
                sandboxed: sandboxed
            ) { url, _ -> ReportDestinationHealthStatus in
                do {
                    guard try reachabilityChecker(url) else { return .unreachable }
                } catch {
                    return .unreachable
                }

                let values: ReportDestinationResourceValues
                do {
                    values = try resourceValuesProvider(url)
                } catch {
                    return .verificationFailed
                }

                guard let isDirectory = values.isDirectory else { return .verificationFailed }
                guard isDirectory else { return .notDirectory }
                if values.volumeIsReadOnly == true { return .notWritable }
                guard let isWritable = values.isWritable else { return .verificationFailed }
                return isWritable ? .ready : .notWritable
            }
            return ReportDestinationHealthResult(
                status: access.value,
                bookmarkWasStale: access.metadata.bookmarkWasStale,
                refreshedBookmarkData: access.metadata.refreshedBookmarkData
            )
        } catch let error as ReportFolderAccessError {
            let status: ReportDestinationHealthStatus
            switch error {
            case .resolutionFailed:
                status = .resolutionFailed
            case .securityScopeDenied:
                status = .permissionDenied
            case .refreshFailed:
                status = .refreshFailed
            }
            return ReportDestinationHealthResult(
                status: status,
                bookmarkWasStale: error.bookmarkWasStale,
                refreshedBookmarkData: nil
            )
        } catch {
            return ReportDestinationHealthResult(
                status: .verificationFailed,
                bookmarkWasStale: nil,
                refreshedBookmarkData: nil
            )
        }
    }
}

nonisolated struct ReportDestinationHealthSnapshot: Equatable {
    let dailyBookmark: Data?
    let weeklyBookmark: Data?

    func bookmark(for kind: ReportFolderKind) -> Data? {
        switch kind {
        case .daily:
            return dailyBookmark
        case .weekly:
            return weeklyBookmark
        case .csv:
            return nil
        }
    }
}

nonisolated struct ReportDestinationHealthEvaluation: Equatable {
    let daily: ReportDestinationHealthResult
    let weekly: ReportDestinationHealthResult

    func result(for kind: ReportFolderKind) -> ReportDestinationHealthResult {
        switch kind {
        case .daily:
            return daily
        case .weekly:
            return weekly
        case .csv:
            return .notConfigured
        }
    }

    func replacing(_ result: ReportDestinationHealthResult, for kind: ReportFolderKind) -> Self {
        switch kind {
        case .daily:
            return Self(daily: result, weekly: weekly)
        case .weekly:
            return Self(daily: daily, weekly: result)
        case .csv:
            return self
        }
    }

    static func unverified(snapshot: ReportDestinationHealthSnapshot) -> Self {
        func result(_ bookmark: Data?) -> ReportDestinationHealthResult {
            bookmark == nil
                ? .notConfigured
                : ReportDestinationHealthResult(
                    status: .notChecked,
                    bookmarkWasStale: nil,
                    refreshedBookmarkData: nil
                )
        }
        return Self(
            daily: result(snapshot.dailyBookmark),
            weekly: result(snapshot.weeklyBookmark)
        )
    }
}

extension ReportDestinationHealthProbe {
    func evaluate(
        snapshot: ReportDestinationHealthSnapshot,
        sandboxed: Bool
    ) -> ReportDestinationHealthEvaluation {
        ReportDestinationHealthEvaluation(
            daily: check(bookmarkData: snapshot.dailyBookmark, sandboxed: sandboxed),
            weekly: check(bookmarkData: snapshot.weeklyBookmark, sandboxed: sandboxed)
        )
    }
}
