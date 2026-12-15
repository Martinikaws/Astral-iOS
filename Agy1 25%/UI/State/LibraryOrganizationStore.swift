// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Persistent library organization store (grid/list layout, sort mode, pins, folders, custom order)
// wired to Agy2's `AppSettings` behind `LibraryOrganizationStorageProtocol`.

import Combine
import Foundation
import SwiftUI

protocol LibraryOrganizationStorageProtocol: AnyObject {
    var isGridView: Bool { get set }
    var sortMode: LibrarySortMode { get set }
    func loadPinnedIDs() -> Set<String>
    func savePinnedIDs(_ ids: Set<String>)
    func loadCustomOrderKeys(level: String) -> [String]
    func saveCustomOrderKeys(_ keys: [String], level: String)
    func resetCustomOrder()
    func loadFolders() -> [LibraryFolder]
    func saveFolders(_ folders: [LibraryFolder])
}

/// Concrete storage adapter backed by Agy2's `AppSettings`.
final class AppSettingsLibraryOrganizationStorage: LibraryOrganizationStorageProtocol {
    private let settings: AppSettings
    private static let pinnedKey = "pinned_items"
    private static let foldersKey = "library_folders_v1"

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    var isGridView: Bool {
        get { settings.libraryGridView }
        set { settings.libraryGridView = newValue }
    }

    var sortMode: LibrarySortMode {
        get {
            LibrarySortMode(rawValue: settings.librarySortOrder.rawValue) ?? .custom
        }
        set {
            if let mapped = LibrarySortOrder(rawValue: newValue.rawValue) {
                settings.librarySortOrder = mapped
            }
        }
    }

    func loadPinnedIDs() -> Set<String> {
        settings.store.stringSet(forKey: Self.pinnedKey, in: .libraryPrefs)
    }

    func savePinnedIDs(_ ids: Set<String>) {
        settings.store.setStringSet(ids, forKey: Self.pinnedKey, in: .libraryPrefs)
    }

    func loadCustomOrderKeys(level: String) -> [String] {
        settings.customLibraryOrder(level: level)
    }

    func saveCustomOrderKeys(_ keys: [String], level: String) {
        settings.saveCustomLibraryOrder(level: level, keys: keys)
    }

    func resetCustomOrder() {
        settings.resetCustomLibraryOrder()
    }

    func loadFolders() -> [LibraryFolder] {
        guard let raw = settings.store.string(forKey: Self.foldersKey, in: .libraryPrefs),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([LibraryFolder].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveFolders(_ folders: [LibraryFolder]) {
        guard let data = try? JSONEncoder().encode(folders),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        settings.store.setString(text, forKey: Self.foldersKey, in: .libraryPrefs)
    }
}

@MainActor
final class LibraryOrganizationStore: ObservableObject {
    @Published private(set) var isGridView: Bool
    @Published private(set) var sortMode: LibrarySortMode
    @Published private(set) var pinnedIDs: Set<String>
    @Published private(set) var customOrderKeys: [String]
    @Published private(set) var folders: [LibraryFolder]
    @Published var activeFolderID: String?

    private let storage: any LibraryOrganizationStorageProtocol

    init(storage: any LibraryOrganizationStorageProtocol = AppSettingsLibraryOrganizationStorage()) {
        self.storage = storage
        self.isGridView = storage.isGridView
        self.sortMode = storage.sortMode
        self.pinnedIDs = storage.loadPinnedIDs()
        self.customOrderKeys = storage.loadCustomOrderKeys(level: AppSettings.libraryOrderRootLevel)
        self.folders = storage.loadFolders()
    }

    var activeFolder: LibraryFolder? {
        guard let activeFolderID else { return nil }
        return folders.first { $0.id == activeFolderID }
    }

    private var currentOrderLevel: String {
        activeFolderID ?? AppSettings.libraryOrderRootLevel
    }

    func toggleGridView() {
        isGridView.toggle()
        storage.isGridView = isGridView
    }

    func setSortMode(_ mode: LibrarySortMode) {
        sortMode = mode
        storage.sortMode = mode
    }

    func isPinned(_ id: String) -> Bool {
        pinnedIDs.contains(id)
    }

    func togglePin(for id: String) {
        let next = LibraryOrganizationLogic.togglingPin(itemID: id, in: pinnedIDs)
        pinnedIDs = next
        storage.savePinnedIDs(next)
    }

    func selectFolder(_ folderID: String?) {
        activeFolderID = folderID
        customOrderKeys = storage.loadCustomOrderKeys(level: currentOrderLevel)
    }

    func createFolder(name: String) {
        let updated = LibraryOrganizationLogic.creatingFolder(name: name, in: folders)
        guard updated != folders else { return }
        folders = updated
        storage.saveFolders(updated)
    }

    func renameFolder(id: String, name: String) {
        let updated = LibraryOrganizationLogic.renamingFolder(id: id, name: name, in: folders)
        guard updated != folders else { return }
        folders = updated
        storage.saveFolders(updated)
    }

    func deleteFolder(id: String) {
        let updated = LibraryOrganizationLogic.deletingFolder(id: id, in: folders)
        folders = updated
        storage.saveFolders(updated)
        if activeFolderID == id {
            selectFolder(nil)
        }
    }

    func assign(itemID: String, toFolderID folderID: String) {
        let updated = LibraryOrganizationLogic.assigning(itemID: itemID, toFolderID: folderID, in: folders)
        folders = updated
        storage.saveFolders(updated)
    }

    func remove(itemID: String, fromFolderID folderID: String) {
        let updated = LibraryOrganizationLogic.removing(itemID: itemID, fromFolderID: folderID, in: folders)
        folders = updated
        storage.saveFolders(updated)
    }

    func moveItemUp(id: String, in visibleEntries: [LibraryEntryItem]) {
        let updatedKeys = LibraryOrganizationLogic.movingItem(
            id: id,
            by: -1,
            in: visibleEntries.map(\.id)
        )
        customOrderKeys = updatedKeys
        sortMode = .custom
        storage.saveCustomOrderKeys(updatedKeys, level: currentOrderLevel)
    }

    func moveItemDown(id: String, in visibleEntries: [LibraryEntryItem]) {
        let updatedKeys = LibraryOrganizationLogic.movingItem(
            id: id,
            by: 1,
            in: visibleEntries.map(\.id)
        )
        customOrderKeys = updatedKeys
        sortMode = .custom
        storage.saveCustomOrderKeys(updatedKeys, level: currentOrderLevel)
    }

    func resetCustomOrder() {
        customOrderKeys = []
        sortMode = .custom
        storage.resetCustomOrder()
    }

    /// Applies active folder scoping, pin elevation, and sort order to a list of `LibraryEntryItem`s.
    func organizedEntries(from entries: [LibraryEntryItem]) -> [LibraryEntryItem] {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let descriptors = entries.map {
            LibraryOrganizableItem(
                id: $0.id,
                title: $0.title,
                subtitle: $0.subtitle,
                defaultPinned: $0.isPinned
            )
        }
        let ordered = LibraryOrganizationLogic.organize(
            items: descriptors,
            sortMode: sortMode,
            pinnedIDs: pinnedIDs,
            customOrderKeys: customOrderKeys,
            activeFolder: activeFolder
        )
        return ordered.compactMap { descriptor in
            guard let base = byID[descriptor.id] else { return nil }
            let effectivelyPinned = pinnedIDs.contains(base.id) || base.isPinned
            if effectivelyPinned == base.isPinned {
                return base
            }
            return LibraryEntryItem(
                id: base.id,
                kind: base.kind,
                title: base.title,
                subtitle: base.subtitle,
                isPinned: effectivelyPinned,
                accentHex: base.accentHex,
                artworkURL: base.artworkURL
            )
        }
    }
}
