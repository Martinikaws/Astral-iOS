// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without local Swift compiler; runs via macOS CI SwiftPM).

import XCTest
@testable import AstralUILogic

final class Round2UILogicTests: XCTestCase {

    // MARK: - Home Shelf Composer

    func testHomeShortcutsPreferProviderFeedWhenPresent() {
        let provider = [
            HomeShelfCardDescriptor(id: "spotify:playlist:1", kind: .playlist, title: "Daily Mix 1", subtitle: "Playlist", systemImage: "music.note.list", accentHex: 0x112233)
        ]
        let library = [
            HomeShelfCardDescriptor(id: "spotify:album:2", kind: .album, title: "Saved Album", subtitle: "Album", systemImage: "square.stack", accentHex: 0x445566)
        ]

        let result = HomeShelfComposer.composeShortcuts(
            providerShortcuts: provider,
            libraryCollections: library,
            includeLikedSongsShortcut: true
        )

        XCTAssertEqual(result.map(\.id), ["spotify:playlist:1"])
    }

    func testHomeShortcutsFallbackToLikedAndLibraryWithoutDuplicates() {
        let library = [
            HomeShelfCardDescriptor(id: "spotify:playlist:a", kind: .playlist, title: "A", subtitle: "Playlist", systemImage: "music.note.list", accentHex: 0x111111),
            HomeShelfCardDescriptor(id: "spotify:playlist:a", kind: .playlist, title: "A Dup", subtitle: "Playlist", systemImage: "music.note.list", accentHex: 0x111111),
            HomeShelfCardDescriptor(id: "spotify:album:b", kind: .album, title: "B", subtitle: "Album", systemImage: "square.stack", accentHex: 0x222222)
        ]

        let result = HomeShelfComposer.composeShortcuts(
            providerShortcuts: [],
            libraryCollections: library,
            includeLikedSongsShortcut: true,
            likedSongsSubtitle: "Playlist • 42 songs",
            limit: 6
        )

        XCTAssertEqual(result.map(\.id), ["astral:collection:liked", "spotify:playlist:a", "spotify:album:b"])
        XCTAssertEqual(result.first?.subtitle, "Playlist • 42 songs")
    }

    func testHomeShelvesComposeJumpBackInLibraryAndFilterByAffinity() {
        let recent = [
            HomeShelfCardDescriptor(id: "spotify:track:1", kind: .track, title: "Track 1", subtitle: "Artist", systemImage: "music.note", accentHex: 0x111111)
        ]
        let library = [
            HomeShelfCardDescriptor(id: "spotify:playlist:shortcut", kind: .playlist, title: "Shortcut", subtitle: "Playlist", systemImage: "music.note.list", accentHex: 0x222222),
            HomeShelfCardDescriptor(id: "spotify:album:extra", kind: .album, title: "Extra Album", subtitle: "Album", systemImage: "square.stack", accentHex: 0x333333)
        ]
        let fallback = [
            HomeShelfDescriptor(id: "live:playlists:top", title: "Playlists to Explore", affinity: .music, items: [
                HomeShelfCardDescriptor(id: "spotify:playlist:top1", kind: .playlist, title: "Top Hits", subtitle: "Playlist", systemImage: "music.note.list", accentHex: 0x444444)
            ]),
            HomeShelfDescriptor(id: "live:podcasts:featured", title: "Featured Podcasts", affinity: .podcasts, items: [
                HomeShelfCardDescriptor(id: "spotify:show:1", kind: .playlist, title: "Show 1", subtitle: "Podcast", systemImage: "mic.fill", accentHex: 0x555555)
            ])
        ]

        let composed = HomeShelfComposer.composeShelves(
            providerShelves: [],
            catalogFallbackShelves: fallback,
            recentlyPlayedTracks: recent,
            libraryCollections: library,
            shortcutIDs: ["spotify:playlist:shortcut"]
        )

        XCTAssertEqual(composed.map(\.id), [
            "live:shelf:jump-back-in",
            "live:shelf:from-your-library",
            "live:playlists:top",
            "live:podcasts:featured"
        ])
        XCTAssertEqual(composed[1].items.map(\.id), ["spotify:album:extra"])
        XCTAssertEqual(HomeShelfComposer.filterShelves(composed, for: .podcasts).map(\.id), ["live:podcasts:featured"])
        XCTAssertEqual(HomeShelfComposer.filterShelves(composed, for: .music).count, 3)
    }

    // MARK: - Search Filters, Source Inference & History

    func testSearchSourceInferenceAndFilterSupport() {
        XCTAssertEqual(SearchMediaSource.infer(fromURI: "spotify:track:123"), .spotify)
        XCTAssertEqual(SearchMediaSource.infer(fromURI: "ytmusic:track:abc"), .youtubeMusic)
        XCTAssertEqual(SearchMediaSource.infer(fromURI: "local:playlist:xyz"), .local)
        XCTAssertEqual(SearchMediaSource.infer(fromURI: "astral:track:1"), .unknown)

        XCTAssertTrue(SearchResultTypeFilter.songs.isSupported(hasTypedSearchProvider: false, isMock: false))
        XCTAssertFalse(SearchResultTypeFilter.artists.isSupported(hasTypedSearchProvider: false, isMock: false))
        XCTAssertTrue(SearchResultTypeFilter.artists.isSupported(hasTypedSearchProvider: true, isMock: false))
        XCTAssertTrue(SearchResultTypeFilter.podcasts.isSupported(hasTypedSearchProvider: false, isMock: true))
    }

    func testSearchHistoryDeduplicatesAndCapsAtMax() {
        var entries: [SearchHistoryEntry] = []
        for idx in 1...25 {
            entries = SearchHistoryLogic.adding(
                SearchHistoryEntry(type: "query", key: "term \(idx)", title: "Term \(idx)"),
                to: entries,
                maxItems: 20
            )
        }
        XCTAssertEqual(entries.count, 20)
        XCTAssertEqual(entries.first?.key, "term 25")

        // Re-adding an existing entry (case-insensitively) promotes it to front without duplicating.
        entries = SearchHistoryLogic.adding(
            SearchHistoryEntry(type: "query", key: "TERM 10", title: "Term 10"),
            to: entries,
            maxItems: 20
        )
        XCTAssertEqual(entries.count, 20)
        XCTAssertEqual(entries.first?.key, "TERM 10")

        entries = SearchHistoryLogic.removing(type: "query", key: "TERM 10", from: entries)
        XCTAssertEqual(entries.count, 19)
    }

    // MARK: - Library Organization

    func testLibraryOrganizationPinsSortModesFoldersAndCustomMove() {
        let items = [
            LibraryOrganizableItem(id: "c", title: "Zephyr", subtitle: "Creator B"),
            LibraryOrganizableItem(id: "a", title: "Alpha", subtitle: "Creator C"),
            LibraryOrganizableItem(id: "b", title: "Middle", subtitle: "Creator A")
        ]

        // Alphabetical with "c" pinned -> c comes first, then a, b.
        let alphaPinned = LibraryOrganizationLogic.organize(
            items: items,
            sortMode: .alphabetical,
            pinnedIDs: ["c"],
            customOrderKeys: [],
            activeFolder: nil
        )
        XCTAssertEqual(alphaPinned.map(\.id), ["c", "a", "b"])

        // Creator sort without pins -> b (Creator A), c (Creator B), a (Creator C).
        let creatorSorted = LibraryOrganizationLogic.organize(
            items: items,
            sortMode: .creator,
            pinnedIDs: [],
            customOrderKeys: [],
            activeFolder: nil
        )
        XCTAssertEqual(creatorSorted.map(\.id), ["b", "c", "a"])

        // Custom order move.
        let moved = LibraryOrganizationLogic.movingItem(id: "b", by: -1, in: ["c", "a", "b"])
        XCTAssertEqual(moved, ["c", "b", "a"])

        // Folder creation, assignment, and scoped organization.
        var folders = LibraryOrganizationLogic.creatingFolder(name: "  Night  ", in: [])
        XCTAssertEqual(folders.count, 1)
        XCTAssertEqual(folders[0].name, "Night")

        folders = LibraryOrganizationLogic.assigning(itemID: "a", toFolderID: folders[0].id, in: folders)
        folders = LibraryOrganizationLogic.assigning(itemID: "b", toFolderID: folders[0].id, in: folders)

        let folderScoped = LibraryOrganizationLogic.organize(
            items: items,
            sortMode: .alphabetical,
            pinnedIDs: [],
            customOrderKeys: [],
            activeFolder: folders[0]
        )
        XCTAssertEqual(folderScoped.map(\.id), ["a", "b"])
    }

    // MARK: - Playlist Editing

    func testPlaylistNameValidationAndFindInPlaylist() {
        XCTAssertNil(PlaylistEditingLogic.normalizedPlaylistName("   "))
        XCTAssertEqual(PlaylistEditingLogic.normalizedPlaylistName("  My Mix  "), "My Mix")

        let colID = PlaylistEditingLogic.localCollectionID(forPlaylistID: "abc-123")
        XCTAssertEqual(colID, "local:playlist:abc-123")
        XCTAssertEqual(PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: colID), "abc-123")
        XCTAssertNil(PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: "spotify:playlist:xyz"))

        let tracks = [
            PlaylistTrackSummary(key: "1", id: "t1", title: "Starlight Drift", artistName: "Lyra", albumTitle: "Celestial"),
            PlaylistTrackSummary(key: "2", id: "t2", title: "Solar Wind", artistName: "Vespera", albumTitle: "Heliosphere")
        ]
        XCTAssertEqual(PlaylistEditingLogic.filterTracks(tracks, matching: "vesp").map(\.id), ["t2"])
        XCTAssertEqual(PlaylistEditingLogic.filterTracks(tracks, matching: "celestial").map(\.id), ["t1"])
        XCTAssertEqual(PlaylistEditingLogic.reordered(["a", "b", "c"], fromIndex: 2, toIndex: 0), ["c", "a", "b"])
    }

    // MARK: - Queue Sections & Swipe-to-Queue

    func testQueueSectionsSplitAndPruning() {
        let allIDs = ["t0#0", "t1#0", "t2#0", "t3#0"]
        let split = QueueSectionsLogic.splitUpcoming(
            allOccurrenceIDs: allIDs,
            currentIndex: 0,
            manualQueuedIDs: ["t2#0"]
        )
        XCTAssertEqual(split.manualQueued.map(\.occurrenceID), ["t2#0"])
        XCTAssertEqual(split.manualQueued.map(\.queueIndex), [2])
        XCTAssertEqual(split.contextUpcoming.map(\.occurrenceID), ["t1#0", "t3#0"])

        let pruned = QueueSectionsLogic.prunedManualIDs(
            ["t0#0", "t2#0", "gone#0"],
            allOccurrenceIDs: allIDs,
            currentIndex: 0
        )
        XCTAssertEqual(pruned, ["t2#0"])
    }

    func testSwipeToQueueGestureThresholdsRejectVerticalScroll() {
        XCTAssertEqual(SwipeToQueueGestureLogic.resolveAction(translationX: 40, translationY: 0), .none)
        XCTAssertEqual(SwipeToQueueGestureLogic.resolveAction(translationX: 60, translationY: 10), .addToQueue)
        XCTAssertEqual(SwipeToQueueGestureLogic.resolveAction(translationX: 120, translationY: 15), .playNext)
        // Diagonal/vertical scroll must not trigger queue gesture.
        XCTAssertEqual(SwipeToQueueGestureLogic.resolveAction(translationX: 80, translationY: 70), .none)
        XCTAssertEqual(SwipeToQueueGestureLogic.resolveAction(translationX: -80, translationY: 0), .none)
    }

    // MARK: - Adaptive Window, Squared Dock & Resize Fallback

    func testAdaptiveThresholdsAndSquaredDockCutoffs() {
        // 599x480 -> compact width, not large, falls back to compact folding bar.
        let narrow = AdaptiveWindowCalculator(isPadIdiom: true, windowWidth: 599, windowHeight: 480)
        XCTAssertFalse(narrow.isLarge)
        XCTAssertFalse(narrow.usesTabletShell)
        XCTAssertEqual(narrow.squaredDockPresentation, .compactFolding)
        XCTAssertTrue(narrow.squaredScrollFoldingEnabled)

        // 600x479 -> short-and-wide, NOT large, Squared uses compact folding bar.
        let shortWide = AdaptiveWindowCalculator(isPadIdiom: true, windowWidth: 600, windowHeight: 479)
        XCTAssertFalse(shortWide.isLarge)
        XCTAssertTrue(shortWide.isShortAndWide)
        XCTAssertTrue(shortWide.usesTabletShell)
        XCTAssertEqual(shortWide.squaredDockPresentation, .compactFolding)
        XCTAssertTrue(shortWide.squaredScrollFoldingEnabled)

        // 639x900 -> large window, available = 607, tabsShare = (607 - 8) * 0.4 = 239.6 < 240 -> largeStacked, no folding!
        let justBelowSplit = AdaptiveWindowCalculator(isPadIdiom: true, windowWidth: 639, windowHeight: 900)
        XCTAssertTrue(justBelowSplit.isLarge)
        XCTAssertEqual(justBelowSplit.squaredDockPresentation, .largeStacked)
        XCTAssertFalse(justBelowSplit.squaredScrollFoldingEnabled)
        XCTAssertEqual(justBelowSplit.squaredBottomClearance(hasPlayer: true, isAccessibilitySize: false, isKeyboardVisible: false), 157)

        // 640x900 -> large window, available = 608, tabsShare = (608 - 8) * 0.4 = 240.0 >= 240 -> largeSplit!
        let exactSplit = AdaptiveWindowCalculator(isPadIdiom: true, windowWidth: 640, windowHeight: 900)
        XCTAssertEqual(exactSplit.squaredDockPresentation, .largeSplit(tabsWidth: 240))
        XCTAssertFalse(exactSplit.squaredScrollFoldingEnabled)
        XCTAssertEqual(exactSplit.squaredBottomClearance(hasPlayer: true, isAccessibilitySize: false, isKeyboardVisible: false), 88)
        XCTAssertEqual(exactSplit.squaredBottomClearance(hasPlayer: true, isAccessibilitySize: false, isKeyboardVisible: true), 0)

        // Android reference sizes 800x1280 and 1280x800 + Starry 3-pane 1099/1100 + Squared sleeve 275/276.
        let refLandscape = AdaptiveWindowCalculator(isPadIdiom: true, windowWidth: 1280, windowHeight: 800)
        XCTAssertTrue(refLandscape.isExpanded)
        XCTAssertFalse(refLandscape.isStarryThreePane(playerBoxWidth: 1099))
        XCTAssertTrue(refLandscape.isStarryThreePane(playerBoxWidth: 1100))
        XCTAssertFalse(AdaptiveWindowCalculator.placesShuffleRepeatOverSleeve(sleeveSide: 275))
        XCTAssertTrue(AdaptiveWindowCalculator.placesShuffleRepeatOverSleeve(sleeveSide: 276))

        // Phone idiom always stays in compact fallback even on wide screens.
        let phoneWide = AdaptiveWindowCalculator(isPadIdiom: false, windowWidth: 932, windowHeight: 430)
        XCTAssertFalse(phoneWide.usesTabletShell)
        XCTAssertEqual(phoneWide.squaredDockPresentation, .compactFolding)
    }
}
