// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Playlist editing store & sheets:
// - `PlaylistEditingServiceProtocol`: local protocol stub for Codex's Round 2 live provider playlist
//   mutations (see `sol-a 25%/ROUND2-API-REQUESTS.md` §3).
// - `PlaylistEditingStore`: local-first playlist editing backed by Agy2's `LocalPlaylistsStore`
//   (create, rename, delete, add/remove/reorder tracks) plus remote service delegation when attached.

import Combine
import Foundation
import SwiftUI

/// Local protocol stub for Codex's upcoming Round 2 live provider playlist mutation API.
@MainActor
protocol PlaylistEditingServiceProtocol: AnyObject {
    var canCreateRemotePlaylist: Bool { get }
    var canEditRemotePlaylists: Bool { get }
    func createRemotePlaylist(name: String, description: String?, isPublic: Bool) async throws -> LibraryEntryItem
    func renameRemotePlaylist(uri: String, name: String) async throws
    func deleteRemotePlaylist(uri: String) async throws
    func addTrack(_ trackURI: String, toRemotePlaylist uri: String) async throws
    func removeTrack(_ trackURI: String, fromRemotePlaylist uri: String) async throws
    func reorderTrack(inRemotePlaylist uri: String, fromIndex: Int, toIndex: Int) async throws
}

@MainActor
final class PlaylistEditingStore: ObservableObject {
    @Published private(set) var localPlaylists: [LocalPlaylist] = []
    @Published private(set) var lastFeedbackMessage: String?

    /// Optional Round 2 remote provider playlist mutation hook (Codex).
    var remoteService: (any PlaylistEditingServiceProtocol)?

    private let localStore: LocalPlaylistsStore

    init(localStore: LocalPlaylistsStore? = nil) {
        if let localStore {
            self.localStore = localStore
        } else {
            let dirs = (try? StorageDirectories.appDefault()) ?? StorageDirectories(
                applicationSupportRoot: FileManager.default.temporaryDirectory.appendingPathComponent("Astral", isDirectory: true),
                cachesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("AstralCaches", isDirectory: true)
            )
            self.localStore = LocalPlaylistsStore(directories: dirs)
        }
        self.localStore.load()
        self.localPlaylists = self.localStore.list()
    }

    func reload() {
        localStore.load()
        localPlaylists = localStore.list()
    }

    func clearFeedback() {
        lastFeedbackMessage = nil
    }

    // MARK: - Queries

    func isLocalPlaylist(_ collectionID: String) -> Bool {
        PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID) != nil
    }

    func isEditablePlaylist(_ collectionID: String) -> Bool {
        if isLocalPlaylist(collectionID) {
            return true
        }
        return remoteService?.canEditRemotePlaylists ?? false
    }

    func localPlaylist(forCollectionID collectionID: String) -> LocalPlaylist? {
        guard let rawID = PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID) else {
            return nil
        }
        return localStore.playlist(id: rawID)
    }

    func tracks(forLocalCollectionID collectionID: String) -> [TrackItem] {
        guard let playlist = localPlaylist(forCollectionID: collectionID) else { return [] }
        return playlist.items.map(Self.trackItem(from:))
    }

    func localItems(forLocalCollectionID collectionID: String) -> [LocalPlaylistItem] {
        localPlaylist(forCollectionID: collectionID)?.items ?? []
    }

    func localPlaylistLibraryEntries() -> [LibraryEntryItem] {
        localPlaylists.map { playlist in
            let collectionID = PlaylistEditingLogic.localCollectionID(forPlaylistID: playlist.id)
            let countLabel = playlist.items.count == 1 ? "1 song" : "\(playlist.items.count) songs"
            return LibraryEntryItem(
                id: collectionID,
                kind: .playlist,
                title: playlist.name,
                subtitle: "Local Playlist • \(countLabel)",
                isPinned: false,
                accentHex: Self.stableAccentHex(for: collectionID),
                artworkURL: playlist.items.first.flatMap { URL(string: $0.artUri) }
            )
        }
    }

    // MARK: - Mutations

    @discardableResult
    func createLocalPlaylist(name: String, initialTrack: TrackItem? = nil) -> LocalPlaylist? {
        guard let normalized = PlaylistEditingLogic.normalizedPlaylistName(name) else { return nil }
        let items = initialTrack.map { [Self.localPlaylistItem(from: $0)] } ?? []
        let created = localStore.create(name: normalized, items: items)
        localPlaylists = localStore.list()
        lastFeedbackMessage = "Created playlist \"\(created.name)\"."
        return created
    }

    func renameLocalPlaylist(collectionID: String, newName: String) {
        guard let rawID = PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID),
              let normalized = PlaylistEditingLogic.normalizedPlaylistName(newName) else {
            return
        }
        localStore.rename(id: rawID, name: normalized)
        localPlaylists = localStore.list()
        lastFeedbackMessage = "Renamed playlist to \"\(normalized)\"."
    }

    func deleteLocalPlaylist(collectionID: String) {
        guard let rawID = PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID) else {
            return
        }
        localStore.delete(id: rawID)
        localPlaylists = localStore.list()
        lastFeedbackMessage = "Deleted playlist."
    }

    func addTrack(_ track: TrackItem, toLocalPlaylistID rawPlaylistID: String) {
        let item = Self.localPlaylistItem(from: track)
        localStore.addItem(item, toPlaylist: rawPlaylistID)
        localPlaylists = localStore.list()
        let name = localStore.playlist(id: rawPlaylistID)?.name ?? "playlist"
        lastFeedbackMessage = "Added \"\(track.title)\" to \"\(name)\"."
    }

    func removeItem(key: String, fromLocalCollectionID collectionID: String) {
        guard let rawID = PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID) else {
            return
        }
        localStore.removeItem(key: key, fromPlaylist: rawID)
        localPlaylists = localStore.list()
    }

    func reorderItem(inLocalCollectionID collectionID: String, fromIndex: Int, toIndex: Int) {
        guard let rawID = PlaylistEditingLogic.rawLocalPlaylistID(fromCollectionID: collectionID) else {
            return
        }
        localStore.reorderItem(inPlaylist: rawID, fromIndex: fromIndex, toIndex: toIndex)
        localPlaylists = localStore.list()
    }

    // MARK: - Mapping Helpers

    private static func localPlaylistItem(from track: TrackItem) -> LocalPlaylistItem {
        LocalPlaylistItem(
            uri: track.id,
            title: track.title,
            artist: track.artistName,
            album: track.albumTitle,
            durationMs: Int64(max(0, track.durationSeconds)) * 1000,
            artUri: track.artworkURL?.absoluteString ?? ""
        )
    }

    private static func trackItem(from item: LocalPlaylistItem) -> TrackItem {
        let durationSeconds = Int(max(0, item.durationMs / 1000))
        return TrackItem(
            id: item.uri,
            title: item.title,
            artistName: item.artist,
            albumTitle: item.album,
            durationSeconds: durationSeconds,
            isExplicit: false,
            accentHex: stableAccentHex(for: item.uri),
            artworkURL: item.artUri.isEmpty ? nil : URL(string: item.artUri)
        )
    }

    private static func stableAccentHex(for key: String) -> UInt32 {
        var hash: UInt32 = 2166136261
        for byte in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16777619
        }
        return hash & 0x00FF_FFFF
    }
}

/// Reusable sheet for adding any track to an existing local playlist or creating a new playlist.
@MainActor
struct AddToPlaylistSheetView: View {
    let track: TrackItem

    @EnvironmentObject private var playlistEditor: PlaylistEditingStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss

    @State private var newPlaylistName: String = ""

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                            Text("Create New Playlist")
                                .font(.headline)
                                .astralTitleStyle(tokens: tokens)
                                .foregroundColor(tokens.primaryText)
                                .accessibilityAddTraits(.isHeader)

                            HStack(spacing: tokens.spacingSmall) {
                                TextField("Playlist name", text: $newPlaylistName)
                                    .textFieldStyle(.plain)
                                    .foregroundColor(tokens.primaryText)
                                    .padding(12)
                                    .astralCardChrome(tokens: tokens)

                                Button {
                                    if playlistEditor.createLocalPlaylist(name: newPlaylistName, initialTrack: track) != nil {
                                        dismiss()
                                    }
                                } label: {
                                    Text("Create")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(tokens.onAccent)
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 44)
                                        .background(
                                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                                .fill(tokens.accent)
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(PlaylistEditingLogic.normalizedPlaylistName(newPlaylistName) == nil)
                                .opacity(PlaylistEditingLogic.normalizedPlaylistName(newPlaylistName) == nil ? 0.5 : 1)
                                .accessibilityLabel("Create playlist and add \(track.title)")
                            }
                        }

                        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                            Text("Your Local Playlists")
                                .font(.headline)
                                .astralTitleStyle(tokens: tokens)
                                .foregroundColor(tokens.primaryText)
                                .accessibilityAddTraits(.isHeader)

                            if playlistEditor.localPlaylists.isEmpty {
                                Text("No local playlists yet. Create one above to save this track.")
                                    .font(.subheadline)
                                    .foregroundColor(tokens.secondaryText)
                                    .padding(tokens.spacingMedium)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .astralCardChrome(tokens: tokens)
                            } else {
                                LazyVStack(spacing: tokens.spacingSmall) {
                                    ForEach(playlistEditor.localPlaylists, id: \.id) { playlist in
                                        Button {
                                            playlistEditor.addTrack(track, toLocalPlaylistID: playlist.id)
                                            dismiss()
                                        } label: {
                                            HStack(spacing: tokens.spacingMedium) {
                                                Image(systemName: "music.note.list")
                                                    .font(.system(size: 18, weight: .semibold))
                                                    .foregroundColor(tokens.accent)
                                                    .frame(width: 40, height: 40)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                                            .fill(tokens.accent.opacity(0.16))
                                                    )
                                                    .accessibilityHidden(true)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(playlist.name)
                                                        .font(.body.weight(.semibold))
                                                        .foregroundColor(tokens.primaryText)
                                                        .lineLimit(1)

                                                    Text(playlist.items.count == 1 ? "1 song" : "\(playlist.items.count) songs")
                                                        .font(.caption)
                                                        .foregroundColor(tokens.secondaryText)
                                                }

                                                Spacer(minLength: 8)

                                                Image(systemName: "plus.circle")
                                                    .font(.title3)
                                                    .foregroundColor(tokens.accent)
                                                    .accessibilityHidden(true)
                                            }
                                            .padding(.horizontal, tokens.spacingMedium)
                                            .padding(.vertical, 10)
                                            .astralCardChrome(tokens: tokens)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Add \(track.title) to \(playlist.name)")
                                    }
                                }
                            }
                        }
                    }
                    .padding(tokens.spacingMedium)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundColor(tokens.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
