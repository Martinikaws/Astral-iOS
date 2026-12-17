// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only queue sectioning (Now Playing / Next in Queue / Next Up context)
// and swipe-to-queue gesture threshold logic unit-tested via `sol-b 25%/Package.swift`.

import Foundation

/// Lightweight queue entry descriptor for pure section splitting.
struct QueueSectionEntryDescriptor: Equatable, Hashable, Sendable {
    let occurrenceID: String
    let queueIndex: Int

    init(occurrenceID: String, queueIndex: Int) {
        self.occurrenceID = occurrenceID
        self.queueIndex = queueIndex
    }
}

/// Result of splitting upcoming queue items into manually queued vs context tracks.
struct QueueSectionsSplit: Equatable, Sendable {
    let manualQueued: [QueueSectionEntryDescriptor]
    let contextUpcoming: [QueueSectionEntryDescriptor]
}

enum QueueSectionsLogic {
    /// Splits upcoming entries (indices strictly after `currentIndex`, or all entries when
    /// `currentIndex == nil`) into manually queued items and remaining context items.
    static func splitUpcoming(
        allOccurrenceIDs: [String],
        currentIndex: Int?,
        manualQueuedIDs: Set<String>
    ) -> QueueSectionsSplit {
        let startIndex: Int
        if let currentIndex, allOccurrenceIDs.indices.contains(currentIndex) {
            startIndex = currentIndex + 1
        } else {
            startIndex = 0
        }
        guard startIndex < allOccurrenceIDs.count else {
            return QueueSectionsSplit(manualQueued: [], contextUpcoming: [])
        }

        var manual: [QueueSectionEntryDescriptor] = []
        var context: [QueueSectionEntryDescriptor] = []
        for idx in startIndex..<allOccurrenceIDs.count {
            let occID = allOccurrenceIDs[idx]
            let entry = QueueSectionEntryDescriptor(occurrenceID: occID, queueIndex: idx)
            if manualQueuedIDs.contains(occID) {
                manual.append(entry)
            } else {
                context.append(entry)
            }
        }
        return QueueSectionsSplit(manualQueued: manual, contextUpcoming: context)
    }

    /// Prunes manual-queue tracking IDs that are no longer upcoming (already played or removed).
    static func prunedManualIDs(
        _ manualQueuedIDs: Set<String>,
        allOccurrenceIDs: [String],
        currentIndex: Int?
    ) -> Set<String> {
        let startIndex: Int
        if let currentIndex, allOccurrenceIDs.indices.contains(currentIndex) {
            startIndex = currentIndex + 1
        } else {
            startIndex = 0
        }
        guard startIndex < allOccurrenceIDs.count else { return [] }
        let upcomingIDs = Set(allOccurrenceIDs[startIndex...])
        return manualQueuedIDs.intersection(upcomingIDs)
    }
}

/// Horizontal swipe-to-queue action resolved from drag translation on a track row.
enum SwipeToQueueAction: Equatable, Sendable {
    case none
    case addToQueue
    case playNext
}

enum SwipeToQueueGestureLogic {
    static let addToQueueThreshold: Double = 56
    static let playNextThreshold: Double = 112
    static let maxVisualOffset: Double = 128

    /// Evaluates whether a drag gesture is a valid leading-to-trailing swipe-to-queue gesture
    /// (horizontal dominance >= 1.5x vertical movement so vertical ScrollView scrolling is never hijacked).
    static func resolveAction(
        translationX: Double,
        translationY: Double
    ) -> SwipeToQueueAction {
        guard translationX.isFinite, translationY.isFinite else { return .none }
        guard translationX > 0 else { return .none }
        guard abs(translationX) >= abs(translationY) * 1.5 else { return .none }
        if translationX >= playNextThreshold {
            return .playNext
        }
        if translationX >= addToQueueThreshold {
            return .addToQueue
        }
        return .none
    }

    /// Clamps visual row offset during an active swipe-to-queue drag.
    static func clampedVisualOffset(translationX: Double, translationY: Double) -> Double {
        guard translationX.isFinite, translationY.isFinite else { return 0 }
        guard translationX > 0, abs(translationX) >= abs(translationY) * 1.25 else { return 0 }
        return min(maxVisualOffset, translationX)
    }
}
