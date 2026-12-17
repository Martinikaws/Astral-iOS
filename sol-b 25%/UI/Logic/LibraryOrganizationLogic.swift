// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only library organization logic (sorting, pins, folders, custom order)
// shared by `LibraryOrganizationStore` / `LibraryView` and unit-tested via `sol-b 25%/Package.swift`.

import Foundation

/// Sorting options matching `LibrarySortOrder` in `sol-c 25%/Storage/SettingsStore.swift`.
enum LibrarySortMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case custom = "CUSTOM"
    case recents = "RECENTS"
    case recentlyAdded = "RECENTLY_ADDED"
    case alphabetical = "ALPHABETICAL"
    case creator = "CREATOR"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .custom:
            return "Custom Order"
        case .recents:
            return "Recents"
        case .recentlyAdded:
            return "Recently Added"
        case .alphabetical:
            return "Alphabetical"
        case .creator:
            return "Creator"
        }
    }

    var systemImage: String {
        switch self {
        case .custom:
            return "line.3.horizontal"
        case .recents:
            return "clock"
        case .recentlyAdded:
            return "calendar.badge.plus"
        case .alphabetical:
            return "textformat.abc"
        case .creator:
            return "person"
        }
    }
}

/// User-created folder grouping library collection IDs.
struct LibraryFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var name: String
    var itemIDs: [String]

    init(id: String = UUID().uuidString, name: String, itemIDs: [String] = []) {
        self.id = id
        self.name = name
        self.itemIDs = itemIDs
    }
}

/// Pure descriptor for sorting and organizing library rows without coupling to SwiftUI models.
struct LibraryOrganizableItem: Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let defaultPinned: Bool

    init(id: String, title: String, subtitle: String, defaultPinned: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.defaultPinned = defaultPinned
    }
}

enum LibraryOrganizationLogic {
    static let maxPinnedItems = 8

    /// Organizes `items` by applying optional active folder filtering, pin elevation, and sort mode.
    /// Returns the ordered item IDs along with whether each item is effectively pinned.
    static func organize(
        items: [LibraryOrganizableItem],
        sortMode: LibrarySortMode,
        pinnedIDs: Set<String>,
        customOrderKeys: [String],
        activeFolder: LibraryFolder?
    ) -> [LibraryOrganizableItem] {
        let scopedItems: [LibraryOrganizableItem]
        if let activeFolder {
            let memberSet = Set(activeFolder.itemIDs)
            scopedItems = items.filter { memberSet.contains($0.id) }
        } else {
            scopedItems = items
        }

        let orderIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: customOrderKeys.enumerated().map { ($1, $0) }
        )
        let originalIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: scopedItems.enumerated().map { ($1.id, $0) }
        )

        func isPinned(_ item: LibraryOrganizableItem) -> Bool {
            pinnedIDs.contains(item.id) || item.defaultPinned
        }

        func compareWithinGroup(_ lhs: LibraryOrganizableItem, _ rhs: LibraryOrganizableItem) -> Bool {
            switch sortMode {
            case .custom:
                let leftOrder = orderIndex[lhs.id] ?? Int.max
                let rightOrder = orderIndex[rhs.id] ?? Int.max
                if leftOrder != rightOrder {
                    return leftOrder < rightOrder
                }
                return (originalIndex[lhs.id] ?? 0) < (originalIndex[rhs.id] ?? 0)
            case .recents:
                return (originalIndex[lhs.id] ?? 0) < (originalIndex[rhs.id] ?? 0)
            case .recentlyAdded:
                // Reverse provider order when distinct recents/added timestamps are unavailable.
                return (originalIndex[lhs.id] ?? 0) < (originalIndex[rhs.id] ?? 0)
            case .alphabetical:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return (originalIndex[lhs.id] ?? 0) < (originalIndex[rhs.id] ?? 0)
            case .creator:
                let cmp = lhs.subtitle.localizedCaseInsensitiveCompare(rhs.subtitle)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }

        let pinned = scopedItems.filter(isPinned).sorted(by: compareWithinGroup)
        let unpinned = scopedItems.filter { !isPinned($0) }.sorted(by: compareWithinGroup)
        return pinned + unpinned
    }

    static func togglingPin(
        itemID: String,
        in pinnedIDs: Set<String>,
        maxPins: Int = maxPinnedItems
    ) -> Set<String> {
        var next = pinnedIDs
        if next.contains(itemID) {
            next.remove(itemID)
        } else if next.count < max(1, maxPins) {
            next.insert(itemID)
        }
        return next
    }

    /// Moves `itemID` one position earlier (`delta = -1`) or later (`delta = +1`) inside the current
    /// visible ID list, returning the updated full custom order key list.
    static func movingItem(
        id itemID: String,
        by delta: Int,
        in visibleIDs: [String]
    ) -> [String] {
        guard delta != 0, let currentIndex = visibleIDs.firstIndex(of: itemID) else {
            return visibleIDs
        }
        let targetIndex = min(max(currentIndex + delta, 0), visibleIDs.count - 1)
        guard targetIndex != currentIndex else { return visibleIDs }
        var updated = visibleIDs
        let moved = updated.remove(at: currentIndex)
        updated.insert(moved, at: targetIndex)
        return updated
    }

    static func creatingFolder(name: String, in folders: [LibraryFolder]) -> [LibraryFolder] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return folders }
        var next = folders
        next.append(LibraryFolder(name: trimmed, itemIDs: []))
        return next
    }

    static func renamingFolder(id: String, name: String, in folders: [LibraryFolder]) -> [LibraryFolder] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return folders }
        return folders.map { folder in
            guard folder.id == id else { return folder }
            var copy = folder
            copy.name = trimmed
            return copy
        }
    }

    static func deletingFolder(id: String, in folders: [LibraryFolder]) -> [LibraryFolder] {
        folders.filter { $0.id != id }
    }

    static func assigning(
        itemID: String,
        toFolderID folderID: String,
        in folders: [LibraryFolder]
    ) -> [LibraryFolder] {
        folders.map { folder in
            var copy = folder
            if copy.id == folderID {
                if !copy.itemIDs.contains(itemID) {
                    copy.itemIDs.append(itemID)
                }
            }
            return copy
        }
    }

    static func removing(
        itemID: String,
        fromFolderID folderID: String,
        in folders: [LibraryFolder]
    ) -> [LibraryFolder] {
        folders.map { folder in
            guard folder.id == folderID else { return folder }
            var copy = folder
            copy.itemIDs.removeAll { $0 == itemID }
            return copy
        }
    }
}
