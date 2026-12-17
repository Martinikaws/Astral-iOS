// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 4 Agy1-owned protocols and ObservableObject stores for Jam, Spotify Connect,
// User Profiles, and Friend Activity. Core conforms to these protocols once Round 4 Core lands
// (hooks documented in `sol-a 25%/ROUND4-API-REQUESTS.md`). Zero sample data in Release builds.

import Combine
import Foundation
import SwiftUI

// MARK: - Jam Protocol & Store

struct JamSessionSnapshot: Equatable, Sendable {
    let sessionID: String
    let inviteURL: URL?
    let hostDisplayName: String
    let isCurrentUserHost: Bool
    let allowGuestControls: Bool
    let participants: [JamParticipantDescriptor]
    let sharedQueueCount: Int
}

@MainActor
protocol JamServiceProtocol: AnyObject {
    func checkJamAvailability() async -> JamAvailabilityDecision
    func currentJamSession() async throws -> JamSessionSnapshot?
    func startJamSession() async throws -> JamSessionSnapshot
    func joinJamSession(inviteToken: String) async throws -> JamSessionSnapshot
    func setJamGuestControlsAllowed(_ allowed: Bool) async throws -> JamSessionSnapshot
    func removeJamParticipant(id: String) async throws -> JamSessionSnapshot
    func leaveJamSession() async throws
    func endJamSession() async throws
}

@MainActor
final class JamStore: ObservableObject {
    @Published private(set) var availability: JamAvailabilityDecision = .unsupportedProvider
    @Published private(set) var session: JamSessionSnapshot?
    @Published private(set) var isBusy: Bool = false
    @Published var errorMessage: String?

    var service: (any JamServiceProtocol)?

    var isServiceAttached: Bool { service != nil }

    var sortedParticipants: [JamParticipantDescriptor] {
        guard let session else { return [] }
        return JamUILogic.sortParticipants(session.participants)
    }

    func refresh() async {
        guard let service else {
            availability = .unsupportedProvider
            session = nil
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        availability = await service.checkJamAvailability()
        do {
            session = try await service.currentJamSession()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startJam() async {
        guard let service else {
            errorMessage = "Jam is not available for the current session."
            return
        }
        guard JamUILogic.canStartJam(availability: availability) else {
            errorMessage = unavailableCopy(for: availability)
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            session = try await service.startJamSession()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func joinJam(inviteInput: String) async {
        guard let token = InboundLinkParser.extractJamInviteToken(from: inviteInput) else {
            errorMessage = "Enter a valid Jam invite link or code."
            return
        }
        guard let service else {
            errorMessage = "Sign in to a supported Spotify session to join a Jam."
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            session = try await service.joinJamSession(inviteToken: token)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setGuestControlsAllowed(_ allowed: Bool) async {
        guard let service, session?.isCurrentUserHost == true else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            session = try await service.setJamGuestControlsAllowed(allowed)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeParticipant(_ participant: JamParticipantDescriptor) async {
        guard let service, let current = session,
              JamUILogic.canRemoveParticipant(actorIsHost: current.isCurrentUserHost, target: participant) else {
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            session = try await service.removeJamParticipant(id: participant.id)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func leaveJam() async {
        guard let service, session != nil else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await service.leaveJamSession()
            session = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func endJam() async {
        guard let service, session?.isCurrentUserHost == true else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await service.endJamSession()
            session = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearSession() {
        session = nil
        availability = .unsupportedProvider
        errorMessage = nil
        isBusy = false
    }

    func unavailableCopy(for decision: JamAvailabilityDecision) -> String {
        switch decision {
        case .available:
            return ""
        case .restrictedFreeAccount:
            return "Starting a Jam requires a Spotify Premium account. You can still join a friend's Jam using an invite link or QR code."
        case .unsupportedProvider:
            return "Jam is only available on signed-in Spotify sessions."
        case .unavailable(let reason):
            return reason
        }
    }
}

// MARK: - Spotify Connect Protocol & Store

@MainActor
protocol ConnectServiceProtocol: AnyObject {
    func fetchConnectDevices() async throws -> [ConnectDeviceDescriptor]
    func transferPlayback(toDeviceID deviceID: String, play: Bool) async throws
    func setConnectDeviceVolume(_ percent: Int, deviceID: String) async throws
}

@MainActor
final class ConnectStore: ObservableObject {
    @Published private(set) var devices: [ConnectDeviceDescriptor] = []
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var transferringDeviceID: String?
    @Published var errorMessage: String?

    var service: (any ConnectServiceProtocol)?

    var isServiceAttached: Bool { service != nil }

    var activeDevice: ConnectDeviceDescriptor? {
        devices.first(where: \.isActive)
    }

    var isPlayingRemotely: Bool {
        guard let active = activeDevice else { return false }
        return !active.isLocalDevice
    }

    private var discoveryGeneration: Int = 0

    func refreshDevices() async {
        guard let service else {
            devices = []
            return
        }
        discoveryGeneration += 1
        let requestGen = discoveryGeneration
        isRefreshing = true
        errorMessage = nil
        defer {
            if requestGen == discoveryGeneration {
                isRefreshing = false
            }
        }
        do {
            let fetched = try await service.fetchConnectDevices()
            guard !Task.isCancelled else { return }
            let snapshotActive = fetched.first(where: \.isActive)?.id
            guard ConnectUILogic.shouldAcceptSnapshot(
                responseGeneration: requestGen,
                latestGeneration: discoveryGeneration,
                pendingTransferDeviceID: transferringDeviceID,
                snapshotActiveDeviceID: snapshotActive
            ) else {
                return
            }
            devices = ConnectUILogic.sortDevices(fetched)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, requestGen == discoveryGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func transferPlayback(to device: ConnectDeviceDescriptor, play: Bool = true) async {
        guard let service else { return }
        discoveryGeneration += 1
        let transferGen = discoveryGeneration
        transferringDeviceID = device.id
        errorMessage = nil
        defer {
            if transferringDeviceID == device.id {
                transferringDeviceID = nil
            }
        }
        do {
            try await service.transferPlayback(toDeviceID: device.id, play: play)
            guard !Task.isCancelled, transferGen == discoveryGeneration else { return }
            devices = ConnectUILogic.sortDevices(
                devices.map { item in
                    ConnectDeviceDescriptor(
                        id: item.id,
                        name: item.name,
                        category: item.category,
                        isActive: item.id == device.id,
                        isLocalDevice: item.isLocalDevice,
                        supportsVolume: item.supportsVolume,
                        volumePercent: item.volumePercent
                    )
                }
            )
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func setVolume(_ percent: Int, for device: ConnectDeviceDescriptor) async {
        guard let service, device.supportsVolume else { return }
        let clamped = ConnectUILogic.clampVolumePercent(percent)
        do {
            try await service.setConnectDeviceVolume(clamped, deviceID: device.id)
            devices = devices.map { item in
                guard item.id == device.id else { return item }
                return ConnectDeviceDescriptor(
                    id: item.id,
                    name: item.name,
                    category: item.category,
                    isActive: item.isActive,
                    isLocalDevice: item.isLocalDevice,
                    supportsVolume: item.supportsVolume,
                    volumePercent: clamped
                )
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearSession() {
        discoveryGeneration += 1
        devices = []
        transferringDeviceID = nil
        isRefreshing = false
        errorMessage = nil
    }
}

// MARK: - User Profiles & Friend Activity Protocol & Store

struct UserProfileSnapshot: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let avatarURL: URL?
    let planBadge: String?
    let followersCount: Int?
    let followingCount: Int?
    let publicPlaylists: [MediaCardItem]
}

struct FriendActivityEntry: Equatable, Identifiable, Sendable {
    let id: String
    let userID: String
    let displayName: String
    let avatarURL: URL?
    let trackURI: String
    let trackTitle: String
    let artistName: String
    let contextURI: String?
    let contextName: String?
    let timestampMs: Int64
}

@MainActor
protocol SocialProfileServiceProtocol: AnyObject {
    func fetchCurrentUserProfile() async throws -> UserProfileSnapshot
    func fetchUserProfile(userID: String) async throws -> UserProfileSnapshot
    func fetchFriendActivity() async throws -> [FriendActivityEntry]
}

@MainActor
final class SocialStore: ObservableObject {
    @Published private(set) var currentUserProfile: UserProfileSnapshot?
    @Published private(set) var viewedProfile: UserProfileSnapshot?
    @Published private(set) var friendActivity: [FriendActivityEntry] = []
    @Published private(set) var isLoadingProfile: Bool = false
    @Published private(set) var isLoadingActivity: Bool = false
    @Published var profileError: String?
    @Published var activityError: String?

    var service: (any SocialProfileServiceProtocol)?

    var isServiceAttached: Bool { service != nil }

    func loadCurrentProfile() async {
        guard let service else {
            currentUserProfile = nil
            return
        }
        isLoadingProfile = true
        profileError = nil
        defer { isLoadingProfile = false }
        do {
            currentUserProfile = try await service.fetchCurrentUserProfile()
        } catch is CancellationError {
            return
        } catch {
            profileError = error.localizedDescription
        }
    }

    func loadProfile(userID: String) async {
        guard let service else {
            viewedProfile = nil
            profileError = "Profiles are unavailable for this session."
            return
        }
        isLoadingProfile = true
        profileError = nil
        defer { isLoadingProfile = false }
        do {
            viewedProfile = try await service.fetchUserProfile(userID: userID)
        } catch is CancellationError {
            return
        } catch {
            profileError = error.localizedDescription
        }
    }

    func loadFriendActivity() async {
        guard let service else {
            friendActivity = []
            return
        }
        isLoadingActivity = true
        activityError = nil
        defer { isLoadingActivity = false }
        do {
            let entries = try await service.fetchFriendActivity()
            friendActivity = entries.sorted { $0.timestampMs > $1.timestampMs }
        } catch is CancellationError {
            return
        } catch {
            activityError = error.localizedDescription
        }
    }

    func clearSession() {
        currentUserProfile = nil
        viewedProfile = nil
        friendActivity = []
        profileError = nil
        activityError = nil
        isLoadingProfile = false
        isLoadingActivity = false
    }
}
