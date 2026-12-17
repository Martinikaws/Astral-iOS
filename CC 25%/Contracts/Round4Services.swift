// SPDX-License-Identifier: GPL-3.0-only
// Astral iOS port: binds Core's Round 4 services (sol-a 25%/Core/Social.swift) to Agy1's
// JamServiceProtocol, ConnectServiceProtocol and SocialProfileServiceProtocol.
// Status: unbuilt. Flat app target only (the UI types do not exist in the Core SwiftPM package).
import Foundation

@MainActor
final class CoreRound4Services: JamServiceProtocol, ConnectServiceProtocol, SocialProfileServiceProtocol {
    private let core: AstralCoreService
    private var social: CoreSocial { core.social }

    private init(core: AstralCoreService) { self.core = core }

    /// AstralApp.bindCoreStores calls this whenever the session's core changes. Only a Spotify core
    /// gets the services; any other leaves them nil so the UI hides Jam, Connect and profiles.
    static func attach(_ core: AstralCoreService?, jam: JamStore, connect: ConnectStore, social: SocialStore) {
        jam.clearSession()
        connect.clearSession()
        social.clearSession()
        let services: CoreRound4Services? = core.flatMap { $0.provider == .spotify ? CoreRound4Services(core: $0) : nil }
        jam.service = services
        connect.service = services
        social.service = services
    }

    // MARK: Jam

    func checkJamAvailability() async -> JamAvailabilityDecision {
        switch await social.jamAvailability() {
        case .available: return .available
        case .restrictedFreeAccount: return .restrictedFreeAccount
        case .unsupportedProvider: return .unsupportedProvider
        case .unavailable(let reason): return .unavailable(reason: reason)
        }
    }

    func currentJamSession() async throws -> JamSessionSnapshot? {
        guard let session = try await social.refreshJam() else { return nil }
        return await snapshot(session)
    }

    func startJamSession() async throws -> JamSessionSnapshot {
        let session = try await social.startJam()
        return await snapshot(session)
    }

    func joinJamSession(inviteToken: String) async throws -> JamSessionSnapshot {
        let session = try await social.joinJam(token: inviteToken)
        return await snapshot(session)
    }

    func setJamGuestControlsAllowed(_ allowed: Bool) async throws -> JamSessionSnapshot {
        let session = try await social.setJamGuestControls(allowed)
        return await snapshot(session)
    }

    func removeJamParticipant(id: String) async throws -> JamSessionSnapshot {
        let session = try await social.removeJamMember(id: id)
        return await snapshot(session)
    }

    func leaveJamSession() async throws { try await social.leaveJam() }

    func endJamSession() async throws { try await social.endJam() }

    private func snapshot(_ session: CoreJamSession) async -> JamSessionSnapshot {
        // The invite link and queue are extras: the session shows without them.
        let invite = try? await social.jamInviteURL()
        let queued = try? await social.jamQueue()
        return JamSessionSnapshot(
            sessionID: session.id,
            inviteURL: invite ?? nil,
            hostDisplayName: session.host?.name ?? "Jam host",
            isCurrentUserHost: session.isOwner,
            allowGuestControls: !session.queueOnly,
            participants: session.members.map {
                JamParticipantDescriptor(id: $0.id, displayName: $0.name, isHost: $0.isHost, isCurrentUser: $0.isCurrentUser)
            },
            sharedQueueCount: (queued ?? nil)?.count ?? 0
        )
    }

    // MARK: Connect

    func fetchConnectDevices() async throws -> [ConnectDeviceDescriptor] {
        let devices = try await social.connectDevices()
        return devices.map { device in
            ConnectDeviceDescriptor(
                id: device.id,
                name: device.name,
                category: ConnectDeviceCategory(rawValue: SocialRead.deviceKind(device.type)) ?? .unknown,
                isActive: device.isActive,
                isLocalDevice: device.isLocal,
                supportsVolume: !device.isLocal && device.volume != nil,
                volumePercent: SocialRead.volumePercent(device.volume)
            )
        }
    }

    func transferPlayback(toDeviceID deviceID: String, play: Bool) async throws {
        try await social.transferPlayback(to: deviceID, play: play)
    }

    func setConnectDeviceVolume(_ percent: Int, deviceID: String) async throws {
        try await social.setDeviceVolume(percent: percent, id: deviceID)
    }

    // MARK: Profiles and Friend Activity

    func fetchCurrentUserProfile() async throws -> UserProfileSnapshot {
        let profile = try await social.currentProfile()
        return Self.profileSnapshot(profile)
    }

    func fetchUserProfile(userID: String) async throws -> UserProfileSnapshot {
        let profile = try await social.userProfile(id: userID)
        return Self.profileSnapshot(profile)
    }

    func fetchFriendActivity() async throws -> [FriendActivityEntry] {
        let rows = try await social.friendActivity()
        return rows.map { row in
            FriendActivityEntry(
                id: row.userURI + "|" + String(row.timestampMs),
                userID: row.userID,
                displayName: row.userName,
                avatarURL: row.userImageURL,
                trackURI: row.trackURI,
                trackTitle: row.trackName,
                artistName: row.artistName,
                contextURI: row.contextURI,
                contextName: row.contextName,
                timestampMs: row.timestampMs
            )
        }
    }

    private static func profileSnapshot(_ profile: CoreUserProfile) -> UserProfileSnapshot {
        UserProfileSnapshot(
            id: profile.id,
            displayName: profile.name,
            avatarURL: profile.imageURL,
            planBadge: profile.plan,
            followersCount: profile.followers,
            followingCount: profile.following,
            publicPlaylists: profile.playlists.map { playlist in
                MediaCardItem(id: playlist.uri, kind: .playlist, title: playlist.name,
                              subtitle: playlist.ownerName ?? "Playlist", systemImage: "music.note.list",
                              accentHex: 0x2B5B6C, artworkURL: playlist.imageURL)
            }
        )
    }
}
