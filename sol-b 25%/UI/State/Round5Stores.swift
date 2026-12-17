// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 stores wrapping Agy2's PassTransferCoordinator and NearbyJamManager (Round 4 hooks).

import Combine
import Foundation
import SwiftUI

// MARK: - Pass Transfer UI Store

@MainActor
final class PassTransferStore: ObservableObject {
    let coordinator: PassTransferCoordinator
    @Published var pendingInboundInvite: PassInvite?
    @Published var isSendSheetPresented: Bool = false
    @Published var isReceiveSheetPresented: Bool = false

    private var cancellable: AnyCancellable?

    init(coordinator: PassTransferCoordinator? = nil) {
        let coordinator = coordinator ?? PassTransferCoordinator()
        self.coordinator = coordinator
        self.cancellable = coordinator.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    var state: PassTransferState {
        coordinator.state
    }

    /// Presents the send confirmation sheet for a `PassInvite` parsed from an inbound deep link.
    func presentInboundInvite(_ invite: PassInvite) {
        pendingInboundInvite = invite
        isSendSheetPresented = true
    }

    func dismissSendSheet() {
        isSendSheetPresented = false
        pendingInboundInvite = nil
        if case .completed = coordinator.state {
            coordinator.reset()
        } else if case .failed = coordinator.state {
            coordinator.reset()
        }
    }

    func dismissReceiveSheet() {
        isReceiveSheetPresented = false
        coordinator.stopReceiving()
    }
}

// MARK: - Nearby Jam BLE UI Store

@MainActor
final class NearbyJamStore: ObservableObject {
    let manager: NearbyJamManager

    private var cancellable: AnyCancellable?

    init(manager: NearbyJamManager? = nil) {
        let manager = manager ?? NearbyJamManager()
        self.manager = manager
        self.cancellable = manager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    /// Synchronizes opt-in Nearby BLE state with the active Jam session.
    func syncJamSession(_ session: JamSessionSnapshot?) {
        manager.syncJamSession(
            sessionId: session?.sessionID,
            isHost: session?.isCurrentUserHost ?? false
        )
    }
}
