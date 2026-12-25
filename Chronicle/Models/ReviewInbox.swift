//
//  ReviewInbox.swift
//  Chronicle
//

import Foundation

nonisolated struct ReviewInbox: Equatable {
    let checkpoint: Int64?
    let rangeStart: Int64
    let rangeEnd: Int64
    /// A deterministic fingerprint of every Activity that could contribute to
    /// this review window. Work-block equality alone cannot detect a late
    /// Activity hidden beneath a user-protected projection.
    let activityDigest: String
    let blocks: [ReviewInboxBlock]
    /// Point and interval notes visible at the fixed review cutoff. Keeping
    /// them in the preview contract makes a note that is added, ended, or
    /// deleted after preview invalidate completion just like a work-block edit.
    let notes: [ReviewInboxNote]

    var isEmpty: Bool { blocks.isEmpty && notes.isEmpty }
    var pendingSeconds: Int64 {
        blocks.reduce(0) { $0 + max(0, $1.endTime - $1.startTime) }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.checkpoint == rhs.checkpoint
            && lhs.rangeStart == rhs.rangeStart
            && lhs.rangeEnd == rhs.rangeEnd
            && lhs.activityDigest == rhs.activityDigest
            && lhs.blocks.count == rhs.blocks.count
            && lhs.notes == rhs.notes
            && zip(lhs.blocks, rhs.blocks).allSatisfy { pair in
                pair.0.matchesVisiblePreview(pair.1)
            }
    }
}

nonisolated enum ReviewNoteKind: String, CaseIterable, Equatable, Sendable {
    case point
    case interval
}

/// A source note exactly as it appeared in a fixed Pending Review preview.
/// `source*` preserves the live row's observed bounds while `startTime` and
/// `endTime` are clipped to this review window.
nonisolated struct ReviewInboxNote: Identifiable, Equatable, Sendable {
    let kind: ReviewNoteKind
    let sourceID: Int64
    let sourceStartTime: Int64
    let sourceEndTime: Int64?
    let startTime: Int64
    let endTime: Int64?
    let text: String

    var id: String { "\(kind.rawValue):\(sourceID)" }
}

nonisolated struct ReviewInboxBlock: Identifiable, Equatable {
    let id: Int64
    let originalStartTime: Int64
    let originalEndTime: Int64
    let startTime: Int64
    let endTime: Int64
    let title: String
    let tagId: Int64?
    let tagName: String?
    let source: WorkBlockSource
    let algorithmVersion: String
    let inferredTitle: String
    let inferredTagId: Int64?
    let primaryAppName: String?
    let evidenceCount: Int
    let hasUserOverride: Bool
    let hasBoundaryOverride: Bool
    /// Persisted boundaries before the fixed review-preview range is applied.
    /// Editing metadata or only one visible boundary must preserve any tail
    /// that arrived just after the preview cutoff.
    let unclippedOriginalStartTime: Int64
    let unclippedOriginalEndTime: Int64
    let unclippedStartTime: Int64
    let unclippedEndTime: Int64

    init(
        id: Int64,
        originalStartTime: Int64,
        originalEndTime: Int64,
        startTime: Int64,
        endTime: Int64,
        title: String,
        tagId: Int64?,
        tagName: String?,
        source: WorkBlockSource,
        algorithmVersion: String,
        inferredTitle: String,
        inferredTagId: Int64?,
        primaryAppName: String?,
        evidenceCount: Int,
        hasUserOverride: Bool,
        hasBoundaryOverride: Bool,
        unclippedOriginalStartTime: Int64? = nil,
        unclippedOriginalEndTime: Int64? = nil,
        unclippedStartTime: Int64? = nil,
        unclippedEndTime: Int64? = nil
    ) {
        self.id = id
        self.originalStartTime = originalStartTime
        self.originalEndTime = originalEndTime
        self.startTime = startTime
        self.endTime = endTime
        self.title = title
        self.tagId = tagId
        self.tagName = tagName
        self.source = source
        self.algorithmVersion = algorithmVersion
        self.inferredTitle = inferredTitle
        self.inferredTagId = inferredTagId
        self.primaryAppName = primaryAppName
        self.evidenceCount = evidenceCount
        self.hasUserOverride = hasUserOverride
        self.hasBoundaryOverride = hasBoundaryOverride
        self.unclippedOriginalStartTime = unclippedOriginalStartTime ?? originalStartTime
        self.unclippedOriginalEndTime = unclippedOriginalEndTime ?? originalEndTime
        self.unclippedStartTime = unclippedStartTime ?? startTime
        self.unclippedEndTime = unclippedEndTime ?? endTime
    }

    var durationSeconds: Int64 { max(0, endTime - startTime) }
    var hasClippedBoundary: Bool {
        unclippedOriginalStartTime != originalStartTime
            || unclippedOriginalEndTime != originalEndTime
            || unclippedStartTime != startTime
            || unclippedEndTime != endTime
    }

    func matchesVisiblePreview(_ other: Self) -> Bool {
        id == other.id
            && originalStartTime == other.originalStartTime
            && originalEndTime == other.originalEndTime
            && startTime == other.startTime
            && endTime == other.endTime
            && title == other.title
            && tagId == other.tagId
            && tagName == other.tagName
            && source == other.source
            && algorithmVersion == other.algorithmVersion
            && inferredTitle == other.inferredTitle
            && inferredTagId == other.inferredTagId
            && primaryAppName == other.primaryAppName
            && evidenceCount == other.evidenceCount
            && hasUserOverride == other.hasUserOverride
            && hasBoundaryOverride == other.hasBoundaryOverride
    }
}
