// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct PlaylistMutationCapabilities: Equatable, Sendable {
    public let canCreatePlaylist: Bool
    public let canEditOwnedPlaylists: Bool
    public let canReorderTracks: Bool
    public let canAddTracks: Bool
}

public struct EditablePlaylist: Equatable, Sendable {
    public let collection: CatalogCollection
    public let canEditDetails: Bool
}

public struct CatalogPlaylistInfo: Equatable, Sendable {
    public let collection: CatalogCollection
    public let description: String?
    public let ownerName: String?
    public let trackCount: Int?
    public let canAdd: Bool
    public let canEditDetails: Bool
    public let isPublic: Bool?
}

enum PlaylistEdit {
    case add([String])
    case remove([String])
    case move(String, before: String?)

    static func validateIDs(_ ids: [String]) throws {
        guard !ids.isEmpty, Set(ids).count == ids.count,
              ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 }) else {
            throw CoreProviderFailure.invalidRequest
        }
    }

    func arguments(uri: String) throws -> CatalogRead.Object {
        guard CatalogRead.spotifyID(uri, kind: "playlist") else { throw CoreProviderFailure.invalidRequest }
        let name: String
        var variables: CatalogRead.Object = ["playlistUri": uri]
        var position: CatalogRead.Object = ["moveType": "BOTTOM_OF_PLAYLIST", "fromUid": NSNull()]
        switch self {
        case .add(let tracks):
            guard !tracks.isEmpty, tracks.allSatisfy({ CatalogRead.spotifyID($0, kind: "track") }) else {
                throw CoreProviderFailure.invalidRequest
            }
            name = "addToPlaylist"
            variables["playlistItemUris"] = tracks
            variables["newPosition"] = position
        case .remove(let ids):
            try Self.validateIDs(ids)
            name = "removeFromPlaylist"
            variables["uids"] = ids
        case .move(let id, let before):
            try Self.validateIDs([id] + (before.map { [$0] } ?? []))
            name = "moveItemsInPlaylist"
            if let before { position = ["moveType": "BEFORE_UID", "fromUid": before] }
            variables["uids"] = [id]
            variables["newPosition"] = position
        }
        // All three mutations have the same persisted document in the reference registry.
        return ["name": name, "hash": "b907ad6b088d5bf7680fa81198996d58398c2d55dfcdf59fcc959e0be98a418a",
                "variables": variables]
    }

    static func move(in songs: [CatalogSong], from: Int, to: Int) throws -> PlaylistEdit {
        guard songs.indices.contains(from), songs.indices.contains(to), from != to,
              let id = songs[from].playlistItemID else { throw CoreProviderFailure.invalidRequest }
        var rest = songs
        rest.remove(at: from)
        if to == rest.count { return .move(id, before: nil) }
        guard let before = rest[to].playlistItemID else { throw CoreProviderFailure.invalidRequest }
        return .move(id, before: before)
    }

    static func removal(in songs: [CatalogSong], uris: [String]) throws -> PlaylistEdit {
        // The URI convenience API refuses ambiguous occurrences. Use the UID API for repeats.
        try validateIDs(uris)
        let groups = Dictionary(grouping: songs, by: \.uri)
        return .remove(try uris.map { uri in
            guard let matches = groups[uri], matches.count == 1, let id = matches.first?.playlistItemID else {
                throw CoreProviderFailure.invalidRequest
            }
            return id
        })
    }

    static func confirmed(_ response: Any) throws {
        guard let root = response as? CatalogRead.Object else { throw CoreProviderFailure.libraryChangeUnconfirmed }
        let checked = try CatalogRead.checked(root, allowPartial: false)
        guard let data = checked["data"] as? CatalogRead.Object, !data.isEmpty else {
            throw CoreProviderFailure.libraryChangeUnconfirmed
        }
        for value in data.values {
            if value as? Bool == true { continue }
            guard let result = value as? CatalogRead.Object, !result.isEmpty else {
                throw CoreProviderFailure.libraryChangeUnconfirmed
            }
            let failures = result["errors"] as? [Any] ?? []
            let type = result["__typename"] as? String ?? ""
            if !failures.isEmpty || type.contains("Error") || result["success"] as? Bool == false {
                throw CoreProviderFailure.providerRejected
            }
        }
    }
}

extension SpotifyWebSession {
    /// A mutation is dispatched at most once. Preserve uncertainty across a reload or timeout.
    func singleWrite(_ method: String, _ arguments: CatalogRead.Object, scope: Int) async throws -> Any {
        try page.checkRequestScope(scope)
        let generation = try await authenticatedGeneration()
        try page.checkRequestScope(scope)
        do {
            let response = try await page.request(method, args: arguments)
            guard generation == page.channel.generation else { throw CoreProviderFailure.libraryChangeUnconfirmed }
            return response
        } catch {
            try Task.checkCancellation()
            if page.requestScope != scope || generation != page.channel.generation ||
                CoreProviderFailure.from(error) == .timedOut {
                throw CoreProviderFailure.libraryChangeUnconfirmed
            }
            throw error
        }
    }

    func membership(_ uri: String) async throws -> Bool {
        _ = try await authenticatedGeneration()
        guard let saved = try await page.request("membership", args: ["uri": uri]) as? Bool else {
            throw CatalogFailure.malformed
        }
        return saved
    }

    func save(_ saved: Bool, uri: String, scope: Int) async throws {
        if try await membership(uri) == saved { return }
        let answer = try await singleWrite("membership", ["uri": uri, "saved": saved], scope: scope)
        guard answer as? Bool == true else { throw CoreProviderFailure.libraryChangeUnconfirmed }
        do {
            for attempt in 0..<4 {
                if attempt > 0 { try await Task.sleep(nanoseconds: 400_000_000) }
                try page.checkRequestScope(scope)
                if try await membership(uri) == saved { return }
            }
        } catch {
            try Task.checkCancellation()
            if CoreProviderFailure.from(error) == .signInRequired { throw error }
        }
        throw CoreProviderFailure.libraryChangeUnconfirmed
    }
}

extension AstralCoreService {
    public var playlistMutationCapabilities: PlaylistMutationCapabilities {
        let spotify = provider == .spotify
        return PlaylistMutationCapabilities(canCreatePlaylist: spotify, canEditOwnedPlaylists: spotify,
                                            canReorderTracks: spotify, canAddTracks: true)
    }

    public func followedArtists(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogArtist> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        let account = try session.spotifyLibrary()
        return try await catalog("followedArtists") { _ in
            var vars = CatalogRead.spotifyLibraryVariables(kind: nil, offset: offset, limit: limit)
            vars["filters"] = ["Artists"]
            let answer = try await account.query(.libraryV3, vars)
            return try CatalogRead.spotifyPage(answer, path: "data.me.libraryV3", offset: offset, limit: limit) { row in
                (row["item"] as? CatalogRead.Object).flatMap(CatalogRead.artist)
            }
        }
    }

    public func followedShows(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<HomeFeedItem> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        let account = try session.spotifyLibrary()
        return try await catalog("followedShows") { scope in
            let probe = try await account.query(.libraryV3, CatalogRead.spotifyLibraryVariables(kind: nil, offset: 0, limit: 1))
            try session.page.checkRequestScope(scope)
            let filters = probe.path("data.me.libraryV3.availableFilters") as? [CatalogRead.Object] ?? []
            let ids = filters.compactMap { $0["id"] as? String }
            let preferred = ids.first { $0.lowercased() == "podcasts" }
            let matching = ids.first { $0.lowercased().contains("podcast") || $0.lowercased().contains("show") }
            var vars = CatalogRead.spotifyLibraryVariables(kind: nil, offset: offset, limit: limit)
            vars["filters"] = [preferred ?? matching ?? "Podcasts"]
            let answer = try await account.query(.libraryV3, vars)
            return try CatalogRead.spotifyPage(answer, path: "data.me.libraryV3", offset: offset, limit: limit) { row in
                guard let wrapper = row["item"] as? CatalogRead.Object,
                      let card = CatalogRead.spotifyCard(wrapper), card.kind == .show else { return nil }
                return card
            }
        }
    }

    private func validateSavedItem(_ uri: String) throws {
        guard ["album", "artist", "playlist", "show", "episode"].contains(where: { CatalogRead.spotifyID(uri, kind: $0) }) else {
            throw CoreProviderFailure.invalidRequest
        }
    }

    public func isLibraryItemSaved(uri: String) async throws -> Bool {
        if uri.hasPrefix("spotify:track:") { return try await isTrackLiked(uri) }
        try validateSavedItem(uri)
        let account = try session.spotifyLibrary()
        return try await catalog("membership") { _ in try await account.membership(uri) }
    }

    public func setLibraryItemSaved(_ saved: Bool, uri: String) async throws {
        if uri.hasPrefix("spotify:track:") { return try await setTrackLiked(saved, trackURI: uri) }
        try validateSavedItem(uri)
        let account = try session.spotifyLibrary()
        try await libraryEdit(uri) { scope in try await account.save(saved, uri: uri, scope: scope) }
    }

    private func libraryEdit<T>(_ key: String, perform: @MainActor (Int) async throws -> T) async throws -> T {
        guard libraryEdits.insert(key).inserted else { throw CoreProviderFailure.libraryBusy }
        defer { libraryEdits.remove(key) }
        return try await catalog("libraryEdit", perform)
    }

    public func playlistInfo(uri: String) async throws -> CatalogPlaylistInfo {
        guard CatalogRead.spotifyID(uri, kind: "playlist") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("playlistInfo") { scope in
            let root = try await account.query(.fetchPlaylist, ["uri": uri, "offset": 0, "limit": 1,
                "enableWatchFeedEntrypoint": false, "includeEpisodeContentRatingsV2": true])
            guard let node = root.path("data.playlistV2") as? CatalogRead.Object,
                  let playlist = CatalogRead.spotifyCollection(node), playlist.uri == uri else { throw CatalogFailure.malformed }
            try account.page.checkRequestScope(scope)
            let access = try await account.page.request("playlist.access", args: ["uri": uri])
            guard let flags = access as? CatalogRead.Object else { throw CatalogFailure.malformed }
            return CatalogPlaylistInfo(collection: playlist, description: node["description"] as? String,
                ownerName: node.path("ownerV2.data.name") as? String, trackCount: node.path("content.totalCount") as? Int,
                canAdd: flags["canAdd"] as? Bool == true, canEditDetails: flags["owner"] as? Bool == true,
                isPublic: flags["visible"] as? Bool)
        }
    }

    public func editablePlaylists() async throws -> [EditablePlaylist] {
        try await catalog("editablePlaylists") { _ in
            switch session {
            case .spotify(let account):
                _ = try await account.authenticatedGeneration()
                guard let rows = try await account.page.request("playlist.lists") as? [CatalogRead.Object] else {
                    throw CatalogFailure.malformed
                }
                return rows.compactMap { row -> EditablePlaylist? in
                    guard row["canAdd"] as? Bool == true, let list = CatalogRead.spotifyCollection(row) else { return nil }
                    return EditablePlaylist(collection: list, canEditDetails: row["owner"] as? Bool == true)
                }
            case .youtubeMusic(let account):
                return try await account.youtubePlaylists(editableOnly: true).map {
                    EditablePlaylist(collection: $0, canEditDetails: false)
                }
            }
        }
    }

    public func createPlaylist(name: String, description: String? = nil, isPublic: Bool = false) async throws -> LibraryCollection {
        let account = try session.spotifyLibrary()
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CoreProviderFailure.invalidRequest }
        return try await libraryEdit("createPlaylist") { scope in
            let result = try await account.singleWrite("playlist.create",
                ["name": title, "description": description ?? "", "visible": isPublic], scope: scope)
            guard let uri = result as? String, CatalogRead.spotifyID(uri, kind: "playlist") else {
                throw CoreProviderFailure.libraryChangeUnconfirmed
            }
            return LibraryCollection(collection: CatalogCollection(kind: .playlist, uri: uri, title: title), artworkURL: nil)
        }
    }

    private func playlistDetails(_ uri: String, method: String, args: CatalogRead.Object) async throws {
        guard CatalogRead.spotifyID(uri, kind: "playlist") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        try await libraryEdit(uri) { scope in
            var values = args
            values["uri"] = uri
            let result = try await account.singleWrite(method, values, scope: scope)
            guard result as? Bool == true else { throw CoreProviderFailure.libraryChangeUnconfirmed }
        }
    }

    public func renamePlaylist(uri: String, name: String, description: String? = nil) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CoreProviderFailure.invalidRequest }
        var fields: CatalogRead.Object = ["name": title]
        fields["description"] = description
        try await playlistDetails(uri, method: "playlist.details", args: fields)
    }

    public func setPlaylistPrivacy(uri: String, isPublic: Bool) async throws {
        try await playlistDetails(uri, method: "playlist.privacy", args: ["visible": isPublic])
    }

    public func setPlaylistCover(uri: String, jpeg: Data?) async throws {
        if let jpeg, !jpeg.starts(with: [0xff, 0xd8, 0xff]) || jpeg.count > 4_194_304 {
            throw CoreProviderFailure.invalidRequest
        }
        try await playlistDetails(uri, method: "playlist.cover", args: ["jpeg": jpeg?.base64EncodedString() ?? ""])
    }

    public func deleteOrUnfollowPlaylist(uri: String) async throws {
        guard CatalogRead.spotifyID(uri, kind: "playlist") else { throw CoreProviderFailure.invalidRequest }
        try await setLibraryItemSaved(false, uri: uri)
    }

    public func addTracks(_ trackURIs: [String], toPlaylist uri: String) async throws {
        guard !trackURIs.isEmpty else { throw CoreProviderFailure.invalidRequest }
        switch session {
        case .spotify:
            _ = try PlaylistEdit.add(trackURIs).arguments(uri: uri)
            try await editPlaylist(uri) { _ in
                stride(from: 0, to: trackURIs.count, by: 100).map {
                    .add(Array(trackURIs[$0..<min($0 + 100, trackURIs.count)]))
                }
            }
        case .youtubeMusic(let account):
            let id = try CatalogRead.youtubeKey(uri, kind: "playlist")
            let videos = try trackURIs.map { value -> String in
                let video = try CatalogRead.youtubeKey(value, kind: "track")
                guard CatalogRead.validYouTubeID(video) else { throw CoreProviderFailure.invalidRequest }
                return video
            }
            try await libraryEdit(uri) { scope in
                let lists = try await account.youtubePlaylists(editableOnly: true)
                guard lists.contains(where: { $0.uri == uri }) else { throw CoreProviderFailure.permissionDenied }
                try account.page.checkRequestScope(scope)
                try await account.addVideos(videos, playlistID: id, scope: scope)
            }
        }
    }

    public func removePlaylistItems(_ ids: [String], fromPlaylist uri: String) async throws {
        try await editPlaylist(uri) { _ in [.remove(ids)] }
    }

    public func movePlaylistItem(_ id: String, before: String?, inPlaylist uri: String) async throws {
        try await editPlaylist(uri) { _ in [.move(id, before: before)] }
    }

    public func removeTracks(_ trackURIs: [String], fromPlaylist uri: String) async throws {
        try await editPlaylist(uri) { account in
            let songs = try await account.browse(uri: uri)
            return [try PlaylistEdit.removal(in: songs, uris: trackURIs)]
        }
    }

    public func reorderPlaylistTrack(uri: String, fromIndex: Int, toIndex: Int) async throws {
        try await editPlaylist(uri) { account in
            let songs = try await account.browse(uri: uri)
            return [try PlaylistEdit.move(in: songs, from: fromIndex, to: toIndex)]
        }
    }

    private func editPlaylist(_ uri: String, changes: @MainActor (SpotifyWebSession) async throws -> [PlaylistEdit]) async throws {
        guard CatalogRead.spotifyID(uri, kind: "playlist") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        try await libraryEdit(uri) { scope in
            let edits = try await changes(account)
            for (index, edit) in edits.enumerated() {
                let arguments = try edit.arguments(uri: uri)
                do {
                    let result = try await account.singleWrite("playlist.items", arguments, scope: scope)
                    try PlaylistEdit.confirmed(result)
                } catch {
                    try Task.checkCancellation()
                    if index > 0 { throw CoreProviderFailure.libraryChangeUnconfirmed }
                    throw error
                }
            }
        }
    }
}
