// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import WebKit
@testable import AstralCore

final class SessionTests: XCTestCase {
    @MainActor
    func testWatchNavigationAndPlayerRecoveryGiveCurrentReadersARetry() async {
        for site in [ProviderPage.Site.youtubeMusic, .spotify] {
            let page = ProviderPage(site: site, dataStore: .nonPersistent(), bridgeScript: "")
            let scope = page.requestScope
            XCTAssertTrue(page.catalogError(CancellationError(), scope: scope) is CancellationError)
            page.invalidateRequests()
            do {
                try page.checkRequestScope(scope)
                XCTFail("Stale page should reject the result")
            } catch {
                XCTAssertEqual(CoreProviderFailure.from(page.catalogError(error, scope: scope)), .pageChanged)
            }
            let unconfirmed = CoreProviderFailure.libraryChangeUnconfirmed
            XCTAssertEqual(CoreProviderFailure.from(page.catalogError(unconfirmed, scope: scope)), unconfirmed)
            let cancelled = Task { @MainActor in
                withUnsafeCurrentTask { $0?.cancel() }
                return page.catalogError(PageChannel.Failure.reloaded, scope: scope) is CancellationError
            }
            let ignored = await cancelled.value
            XCTAssertTrue(ignored)
            page.close()
            XCTAssertTrue(page.catalogError(PageChannel.Failure.reloaded, scope: scope) is CancellationError)
        }
    }

    func testProviderErrors() throws {
        let expired: CatalogRead.Object = ["errors": [["extensions": ["code": "UNAUTHENTICATED"]]]]
        XCTAssertThrowsError(try CatalogRead.checked(expired)) {
            XCTAssertEqual($0 as? CatalogFailure, .expiredSession)
        }
        let denied: CatalogRead.Object = ["error": ["code": 403, "status": "PERMISSION_DENIED"]]
        XCTAssertThrowsError(try CatalogRead.checked(denied)) {
            XCTAssertEqual($0 as? CatalogFailure, .forbidden)
        }
        let busy: CatalogRead.Object = ["errors": [["extensions": ["http": ["status": 429]]]]]
        XCTAssertThrowsError(try CatalogRead.checked(busy)) {
            XCTAssertEqual($0 as? CatalogFailure, .http(429))
        }
        XCTAssertNoThrow(try CatalogRead.checked(["errors": [], "error": NSNull()]))
    }

    func testReadKeepsPartialDataButRejectsAuthFailuresAndMissingData() throws {
        let data: CatalogRead.Object = ["searchV2": ["tracksV2": ["items": []]]]
        let errors = [["message": "A different shelf could not be loaded"]]
        let partial = try CatalogRead.checked(["data": data, "errors": errors])
        XCTAssertEqual(try CatalogRead.spotifyRows(partial), [])
        let throttle: CatalogRead.Object = ["extensions": ["http": ["status": 429]]]
        XCTAssertThrowsError(try CatalogRead.checked(["data": data, "errors": [throttle]], allowPartial: false)) {
            XCTAssertEqual(CoreProviderFailure.from($0), .rateLimited)
        }
        XCTAssertThrowsError(try CatalogRead.checked(["data": NSNull(), "errors": errors])) {
            XCTAssertEqual($0 as? CatalogFailure, .provider)
        }
        let auth: CatalogRead.Object = ["extensions": ["http": ["status": 401]]]
        XCTAssertThrowsError(try CatalogRead.checked(["data": data, "errors": [auth]])) {
            XCTAssertEqual($0 as? CatalogFailure, .expiredSession)
        }
    }

    func testDirectSpotifyTokenSupplierRefreshesOnceWithoutReplayingOnFailure() async {
        var forceRefresh: [Bool] = []
        let session = SpotifySession { force in
            forceRefresh.append(force)
            if !force { throw CatalogFailure.expiredSession }
            return .init(accessToken: "", clientToken: "", appVersion: "test")
        }
        do {
            _ = try await session.search("music")
            XCTFail("Missing credentials must not be sent")
        } catch { XCTAssertEqual(error as? CatalogFailure, .signedOut) }
        XCTAssertEqual(forceRefresh, [false, true])
    }

    @MainActor
    func testRetryAfterExpiryUsesNewCredentialsOnce() async throws {
        var reads = 0
        var refreshes = 0
        let result = try await authenticatedRead(refresh: {
            refreshes += 1
        }, operation: {
            reads += 1
            if refreshes == 0 { throw CatalogFailure.expiredSession }
            return "fresh"
        })
        XCTAssertEqual(result, "fresh")
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(refreshes, 1)
    }

    @MainActor
    func testRetryStopsAndRequiresSignIn() async {
        var reads = 0
        var refreshes = 0
        do {
            try await authenticatedRead(refresh: { refreshes += 1 }, operation: { () -> Void in
                reads += 1
                throw CatalogFailure.expiredSession
            })
            XCTFail("Expected sign-in to be required")
        } catch { XCTAssertEqual(error as? CatalogFailure, .signedOut) }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(refreshes, 1)
    }

    @MainActor
    func testForbiddenIsNotRetried() async {
        do {
            try await authenticatedRead(refresh: { XCTFail("Unexpected renewal") }, operation: { () -> Void in
                throw CatalogFailure.forbidden
            })
            XCTFail("Expected a permission error")
        } catch { XCTAssertEqual(error as? CatalogFailure, .forbidden) }
    }

    @MainActor
    func testBridgeIgnoresOldGenerationAndMapsSessionExpiry() async {
        let channel = PageChannel()
        channel.reset()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 1)
        var failures: [CatalogFailure] = []
        channel.call("catalog", args: [:], send: { _, _ in }, reply: { result in
            if case .failure(let error) = result, let failure = error as? CatalogFailure {
                failures.append(failure)
            } else { XCTFail("Expected a provider session error") }
        })
        let expired = Data(#"{"type":"result","id":1,"ok":false,"status":401}"#.utf8)
        channel.receive(expired, from: 0)
        XCTAssertTrue(failures.isEmpty)
        channel.receive(expired, from: 1)
        channel.receive(expired, from: 1)
        XCTAssertEqual(failures, [.expiredSession])
    }

    @MainActor
    func testCancelledReadDoesNotRefresh() async {
        let cancelled = Task { @MainActor in
            try await authenticatedRead(refresh: {
                XCTFail("Cancelled work must not renew the session")
            }, operation: { () -> Void in
                withUnsafeCurrentTask { $0?.cancel() }
                throw CatalogFailure.expiredSession
            })
        }
        do {
            try await cancelled.value
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor
    func testCancelledRequestIgnoresLateReplyAndLeavesNextRequestUsable() async throws {
        let channel = PageChannel()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        let request = Task { @MainActor in
            _ = try await channel.request("state", args: [:]) { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await request.value
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }

        let answer = try await channel.request("state", args: [:]) { _, fail in
            channel.receive(Data(#"{"type":"result","id":1,"ok":true,"value":"old"}"#.utf8), from: 0)
            channel.receive(Data(#"{"type":"result","id":2,"ok":true,"value":"new"}"#.utf8), from: 0)
            fail(PageChannel.Failure.rejected)
        }
        XCTAssertEqual(answer as? String, "new")
    }

    @MainActor
    func testNavigationBetweenReplyAndResumeInvalidatesResult() async {
        let channel = PageChannel()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        do {
            _ = try await channel.request("state", args: [:]) { _, _ in
                channel.receive(Data(#"{"type":"result","id":1,"ok":true,"value":true}"#.utf8), from: 0)
                channel.reset()
            }
            XCTFail("The result belongs to an old page")
        } catch { XCTAssertEqual(error as? PageChannel.Failure, .reloaded) }
    }
}
