// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android v1.1.13:
//   base/app/src/main/java/com/music/spotui/connect/nearby/NearbyJam.kt
//   base/app/src/main/java/com/music/spotui/connect/nearby/NearbyJamBluetooth.kt
//
// Interoperability notes (iOS CoreBluetooth vs Android v1.1.13 BLE):
//   1. Android host -> iOS guest: SUPPORTED. Android advertises `jamService` UUID and scan-response
//      service data (`INLINE` or `REFERENCE` + GATT read). iOS `CBCentralManager` receives
//      `CBAdvertisementDataServiceDataKey` and decodes inline or reads `jamCharacteristic` via GATT.
//   2. iOS host -> iOS guest: SUPPORTED. iOS `CBPeripheralManager` publishes `jamService` + readable
//      `jamCharacteristic` (containing `encodeRead(id, invitation)`) and advertises `jamService` UUID.
//      When `CBAdvertisementDataServiceDataKey` is absent, the iOS guest connects and reads
//      `jamCharacteristic` via `NearbyJamPayload.decodeReadAnyId(_:)`.
//   3. iOS host -> Android v1.1.13 guest: NOT SUPPORTED by unpatched Android v1.1.13.
//      Apple's `CBPeripheralManager.startAdvertising(_:)` only supports `CBAdvertisementDataServiceUUIDsKey`
//      and `CBAdvertisementDataLocalNameKey` (service data cannot be advertised from iOS), and Android
//      v1.1.13's `NearbyJam.processResult` drops advertisements that lack `serviceData(jamService)`.
//      Use the Jam invite link or QR code when hosting on iOS for Android v1.1.13 guests.

import Combine
import Foundation
import Security
#if canImport(CoreBluetooth)
import CoreBluetooth
#endif

// MARK: - Interoperability Capabilities

/// Plain-language summary of iOS <-> Android Nearby Jam BLE interoperability.
public enum NearbyJamInteroperability {
    public static let androidHostToIOSGuestSupported = true
    public static let iosHostToIOSGuestSupported = true
    /// Apple's `CBPeripheralManager` cannot advertise `CBAdvertisementDataServiceDataKey`, and
    /// Android v1.1.13 requires `serviceData(jamService)` in the scan record before reading GATT.
    public static let iosHostToAndroidV1113GuestSupported = false

    public static let hostLimitationNote =
        "Nearby Bluetooth invites from iPhone/iPad can be discovered by other iOS devices. " +
        "Android v1.1.13 requires BLE service data that iOS cannot advertise; share the Jam link or QR code for Android guests."
}

/// Normalized Bluetooth adapter state for UI binding.
public enum NearbyBluetoothState: String, Equatable, Sendable {
    case unknown
    case resetting
    case unsupported
    case unauthorized
    case poweredOff
    case poweredOn

    public var isReady: Bool { self == .poweredOn }
}

// MARK: - Pure-Swift Sighting Tracker (Unit-Testable)

/// Key uniquely identifying a discovered advertisement or peripheral fallback sighting.
public enum NearbySightingKey: Hashable, Sendable {
    case advertisement(NearbyJamAdvertisement)
    case peripheralFallback(UUID)
}

/// Tracks nearby Jam hosts with 12-second expiry, 16-host cap, and token deduplication
/// (mirrors Android `NearbyJam.kt` `sightings` / `expireSightings` / `publishSightings`).
public struct NearbyJamHostTracker: Sendable {
    private struct Entry: Sendable {
        let key: NearbySightingKey
        var host: NearbyHost
        var lastSeen: TimeInterval
    }

    private var entries: [Entry] = []
    public let expirySeconds: TimeInterval
    public let maxHosts: Int

    public init(
        expirySeconds: TimeInterval = NearbyJamConstants.hostExpirySeconds,
        maxHosts: Int = NearbyJamConstants.maxTrackedHosts
    ) {
        self.expirySeconds = expirySeconds
        self.maxHosts = max(1, maxHosts)
    }

    /// Refreshes `lastSeen` if `key` is already tracked. Returns `true` if already known.
    @discardableResult
    public mutating func touch(key: NearbySightingKey, at now: TimeInterval) -> Bool {
        guard let idx = entries.firstIndex(where: { $0.key == key }) else {
            return false
        }
        entries[idx].lastSeen = now
        return true
    }

    /// Inserts or updates a sighting, evicting the oldest entry if `maxHosts` is reached.
    public mutating func record(
        key: NearbySightingKey,
        invitation: JamInvitation,
        at now: TimeInterval
    ) {
        let host = NearbyHost(name: invitation.hostName, token: invitation.token)
        if let idx = entries.firstIndex(where: { $0.key == key }) {
            entries[idx].host = host
            entries[idx].lastSeen = now
            return
        }
        if entries.count >= maxHosts,
           let oldestIdx = entries.indices.min(by: { entries[$0].lastSeen < entries[$1].lastSeen }) {
            entries.remove(at: oldestIdx)
        }
        entries.append(Entry(key: key, host: host, lastSeen: now))
    }

    /// Drops entries older than `now - expirySeconds`. Returns `true` if any entry was removed.
    @discardableResult
    public mutating func expire(at now: TimeInterval) -> Bool {
        let cutoff = now - expirySeconds
        let before = entries.count
        entries.removeAll { $0.lastSeen < cutoff }
        return entries.count != before
    }

    /// Clears all sightings.
    public mutating func clear() {
        entries.removeAll()
    }

    /// Distinct hosts ordered by first sighting (matching Android `distinctBy { it.token }`).
    public var hosts: [NearbyHost] {
        var seenTokens = Set<String>()
        var result: [NearbyHost] = []
        result.reserveCapacity(entries.count)
        for entry in entries {
            if seenTokens.insert(entry.host.token).inserted {
                result.append(entry.host)
            }
        }
        return result
    }
}

// MARK: - Pure-Swift GATT Offset Slicer (Unit-Testable)

/// Result of slicing a GATT characteristic value for a read request at `offset`.
public enum NearbyGATTReadSlice: Equatable, Sendable {
    case data(Data)
    case invalidOffset
}

/// Slices a GATT characteristic payload at `offset` respecting ATT MTU (`maxChunk` bytes).
public enum NearbyJamGATTReadBuffer {
    public static func slice(_ record: Data, offset: Int, maxChunk: Int = 512) -> NearbyGATTReadSlice {
        guard offset >= 0, offset <= record.count else {
            return .invalidOffset
        }
        let chunkLimit = max(1, maxChunk)
        let start = record.index(record.startIndex, offsetBy: offset)
        let endOffset = min(record.count, offset + chunkLimit)
        let end = record.index(record.startIndex, offsetBy: endOffset)
        return .data(Data(record[start..<end]))
    }
}

// MARK: - CoreBluetooth Manager (iOS 15.0+)

#if canImport(CoreBluetooth)
/// Coordinates opt-in BLE scanning and advertising for Nearby Jam invitations.
///
/// Requires `NSBluetoothAlwaysUsageDescription` in `Info.plist`.
/// Do not instantiate `CBCentralManager` / `CBPeripheralManager` until the user explicitly opts in
/// to Nearby Jam, so iOS does not show a Bluetooth permission prompt on app launch.
@MainActor
public final class NearbyJamManager: ObservableObject {
    @Published public private(set) var centralState: NearbyBluetoothState = .unknown
    @Published public private(set) var peripheralState: NearbyBluetoothState = .unknown
    @Published public private(set) var isAdvertising: Bool = false
    @Published public private(set) var advertiseError: String?
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var scanError: String?
    @Published public private(set) var foundHosts: [NearbyHost] = []

    public var isBluetoothReady: Bool {
        centralState.isReady || peripheralState.isReady
    }

    private let bridge: NearbyBluetoothBridge
    private let tasks = NearbyTasks()
    private var tracker = NearbyJamHostTracker()

    private var activeSessionId: String?
    private var advertisedSessionId: String?
    private var pendingInvitation: JamInvitation?
    private var wantsScan = false

    private struct ActiveRead {
        let peripheralId: UUID
        let key: NearbySightingKey
        let expectedId: Int64?
    }
    private var activeRead: ActiveRead?

    public init() {
        let bridge = NearbyBluetoothBridge()
        self.bridge = bridge
        bridge.onCentralState = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.handleCentralState(state)
            }
        }
        bridge.onPeripheralState = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.handlePeripheralState(state)
            }
        }
        bridge.onDiscover = { [weak self] peripheralId, serviceData in
            Task { @MainActor [weak self] in
                self?.handleDiscovery(peripheralId: peripheralId, serviceData: serviceData)
            }
        }
        bridge.onReadComplete = { [weak self] peripheralId, data in
            Task { @MainActor [weak self] in
                self?.handleReadComplete(peripheralId: peripheralId, data: data)
            }
        }
        bridge.onAdvertiseResult = { [weak self] errorMessage in
            Task { @MainActor [weak self] in
                self?.handleAdvertiseResult(errorMessage: errorMessage)
            }
        }
    }

    /// Synchronizes Nearby Jam state with the active Jam session (mirrors Android `NearbyJam.kt`).
    /// Stops scanning whenever the user joins a Jam, and stops advertising if the hosted session
    /// ends, changes ID, or the user is no longer the host.
    public func syncJamSession(sessionId: String?, isHost: Bool) {
        activeSessionId = sessionId
        if sessionId != nil {
            stopScanning()
        }
        if let advertised = advertisedSessionId,
           sessionId == nil || sessionId != advertised || !isHost {
            stopAdvertising()
        }
    }

    /// Begins opt-in BLE scanning for nearby Jam hosts.
    public func startScanning() {
        guard activeSessionId == nil else { return }
        scanError = nil
        wantsScan = true
        bridge.ensureCentral()
        if centralState.isReady {
            beginCentralScan()
        }
    }

    /// Stops BLE scanning and clears discovered nearby hosts.
    public func stopScanning() {
        wantsScan = false
        isScanning = false
        scanError = nil
        tasks.setExpiry(nil)
        cancelActiveRead()
        bridge.stopScan()
        tracker.clear()
        foundHosts = []
    }

    /// Begins opt-in BLE advertising for the current hosted Jam invitation.
    /// Note: iOS `CBPeripheralManager` cannot include service data, so this advertises to
    /// nearby iOS guests (see `NearbyJamInteroperability.hostLimitationNote`).
    public func startAdvertising(
        inviteLinkOrToken: String,
        hostName: String?,
        sessionId: String,
        sessionJoinToken: String? = nil
    ) {
        stopAdvertising()

        let currentToken = sessionJoinToken.flatMap(NearbyJamPayload.token(from:))
        let linkToken = NearbyJamPayload.token(from: inviteLinkOrToken)
        guard let token = currentToken ?? linkToken else {
            advertiseError = "Invalid Jam invitation token."
            return
        }
        if let linkToken, let currentToken, linkToken != currentToken {
            advertiseError = "Invite link does not match the active Jam session."
            return
        }

        let invitation = JamInvitation(token: token, hostName: hostName)
        let refId = Self.randomReferenceId()
        guard let record = NearbyJamPayload.encodeRead(id: refId, invitation: invitation) else {
            advertiseError = "Unable to encode Jam invitation for Bluetooth."
            return
        }

        pendingInvitation = invitation
        advertisedSessionId = sessionId
        advertiseError = nil
        bridge.setReadRecord(record)
        bridge.ensurePeripheral()

        if peripheralState.isReady {
            isAdvertising = true
            bridge.startAdvertisingService()
        }
    }

    /// Stops BLE advertising and removes the GATT service.
    public func stopAdvertising() {
        pendingInvitation = nil
        advertisedSessionId = nil
        isAdvertising = false
        advertiseError = nil
        bridge.stopAdvertisingService()
    }

    // MARK: - Private Event Handlers

    private func handleCentralState(_ state: NearbyBluetoothState) {
        centralState = state
        switch state {
        case .poweredOn:
            if wantsScan && activeSessionId == nil {
                beginCentralScan()
            }
        case .unauthorized:
            stopScanning()
            scanError = "Bluetooth permission is required to find nearby Jams."
        case .unsupported:
            stopScanning()
            scanError = "Bluetooth LE is not supported on this device."
        case .poweredOff:
            stopScanning()
            scanError = "Turn on Bluetooth to find nearby Jams."
        case .unknown, .resetting:
            break
        }
    }

    private func handlePeripheralState(_ state: NearbyBluetoothState) {
        peripheralState = state
        switch state {
        case .poweredOn:
            if pendingInvitation != nil && !isAdvertising {
                isAdvertising = true
                bridge.startAdvertisingService()
            }
        case .unauthorized:
            stopAdvertising()
            advertiseError = "Bluetooth permission is required to advertise nearby."
        case .unsupported:
            stopAdvertising()
            advertiseError = "Bluetooth LE advertising is not supported on this device."
        case .poweredOff:
            stopAdvertising()
            advertiseError = "Turn on Bluetooth to advertise nearby."
        case .unknown, .resetting:
            break
        }
    }

    private func beginCentralScan() {
        guard !isScanning else { return }
        isScanning = true
        scanError = nil
        bridge.startScan()
        startExpiryLoop()
    }

    private func startExpiryLoop() {
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.isScanning else { break }
                if self.tracker.expire(at: ProcessInfo.processInfo.systemUptime) {
                    self.foundHosts = self.tracker.hosts
                }
            }
        }
        tasks.setExpiry(task)
    }

    private func handleDiscovery(peripheralId: UUID, serviceData: Data?) {
        guard isScanning else { return }
        let now = ProcessInfo.processInfo.systemUptime

        if let serviceData, let adv = NearbyJamPayload.decodeAdvertisement(serviceData) {
            let key = NearbySightingKey.advertisement(adv)
            if tracker.touch(key: key, at: now) {
                return
            }
            switch adv {
            case .inline(let invitation):
                tracker.record(key: key, invitation: invitation, at: now)
                foundHosts = tracker.hosts
            case .reference(let refId):
                beginGATTRead(peripheralId: peripheralId, key: key, expectedId: refId)
            }
        } else if serviceData == nil {
            // iOS host fallback: `CBPeripheralManager` advertises `serviceUUID` without service data.
            let key = NearbySightingKey.peripheralFallback(peripheralId)
            if tracker.touch(key: key, at: now) {
                return
            }
            beginGATTRead(peripheralId: peripheralId, key: key, expectedId: nil)
        }
    }

    private func beginGATTRead(peripheralId: UUID, key: NearbySightingKey, expectedId: Int64?) {
        guard activeRead == nil else { return }
        activeRead = ActiveRead(peripheralId: peripheralId, key: key, expectedId: expectedId)
        bridge.connectAndRead(peripheralId: peripheralId)

        let timeoutNs = UInt64(NearbyJamConstants.gattReadTimeoutSeconds * 1_000_000_000)
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNs)
            guard let self, self.activeRead?.peripheralId == peripheralId else { return }
            self.cancelActiveRead()
        }
        tasks.setReadTimeout(timeoutTask)
    }

    private func handleReadComplete(peripheralId: UUID, data: Data?) {
        guard let current = activeRead, current.peripheralId == peripheralId else {
            return
        }
        cancelActiveRead()

        guard let data else { return }
        let invitation: JamInvitation?
        if let expectedId = current.expectedId {
            invitation = NearbyJamPayload.decodeRead(expectedId: expectedId, data: data)
        } else {
            invitation = NearbyJamPayload.decodeReadAnyId(data)?.invitation
        }

        if let invitation {
            tracker.record(
                key: current.key,
                invitation: invitation,
                at: ProcessInfo.processInfo.systemUptime
            )
            foundHosts = tracker.hosts
        }
    }

    private func cancelActiveRead() {
        tasks.setReadTimeout(nil)
        if let current = activeRead {
            activeRead = nil
            bridge.cancelConnection(peripheralId: current.peripheralId)
        }
    }

    private func handleAdvertiseResult(errorMessage: String?) {
        if let errorMessage {
            stopAdvertising()
            advertiseError = errorMessage
        }
    }

    private static func randomReferenceId() -> Int64 {
        var value: Int64 = 0
        let status = withUnsafeMutableBytes(of: &value) { buf -> OSStatus in
            guard let base = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buf.count, base)
        }
        if status == errSecSuccess {
            return value
        }
        return Int64.random(in: Int64.min...Int64.max)
    }
}

// MARK: - Private CoreBluetooth Delegate Bridge

private final class NearbyTasks: @unchecked Sendable {
    private let lock = NSLock()
    private var expiryTask: Task<Void, Never>?
    private var readTimeoutTask: Task<Void, Never>?

    func setExpiry(_ task: Task<Void, Never>?) {
        lock.lock()
        let old = expiryTask
        expiryTask = task
        lock.unlock()
        old?.cancel()
    }

    func setReadTimeout(_ task: Task<Void, Never>?) {
        lock.lock()
        let old = readTimeoutTask
        readTimeoutTask = task
        lock.unlock()
        old?.cancel()
    }

    deinit {
        lock.lock()
        let expiry = expiryTask
        let timeout = readTimeoutTask
        lock.unlock()
        expiry?.cancel()
        timeout?.cancel()
    }
}

/// Owns `CBCentralManager` and `CBPeripheralManager` on the main queue and forwards `Sendable`
/// events to `NearbyJamManager` without crossing actor boundaries with non-`Sendable` CB types.
private final class NearbyBluetoothBridge: NSObject,
    CBCentralManagerDelegate,
    CBPeripheralDelegate,
    CBPeripheralManagerDelegate,
    @unchecked Sendable
{
    private let serviceUUID = CBUUID(string: NearbyJamConstants.serviceUUIDString)
    private let characteristicUUID = CBUUID(string: NearbyJamConstants.characteristicUUIDString)

    private var central: CBCentralManager?
    private var peripheralManager: CBPeripheralManager?
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var readingPeripheralId: UUID?

    private let recordLock = NSLock()
    private var currentReadRecord: Data?

    var onCentralState: ((NearbyBluetoothState) -> Void)?
    var onPeripheralState: ((NearbyBluetoothState) -> Void)?
    var onDiscover: ((UUID, Data?) -> Void)?
    var onReadComplete: ((UUID, Data?) -> Void)?
    var onAdvertiseResult: ((String?) -> Void)?

    func ensureCentral() {
        if central == nil {
            central = CBCentralManager(
                delegate: self,
                queue: .main,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
    }

    func ensurePeripheral() {
        if peripheralManager == nil {
            peripheralManager = CBPeripheralManager(
                delegate: self,
                queue: .main,
                options: [CBPeripheralManagerOptionShowPowerAlertKey: false]
            )
        }
    }

    func setReadRecord(_ data: Data?) {
        recordLock.lock()
        currentReadRecord = data
        recordLock.unlock()
    }

    func startScan() {
        central?.scanForPeripherals(
            withServices: [serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    func stopScan() {
        central?.stopScan()
        if let id = readingPeripheralId, let peripheral = discoveredPeripherals[id] {
            central?.cancelPeripheralConnection(peripheral)
        }
        readingPeripheralId = nil
        discoveredPeripherals.removeAll()
    }

    func connectAndRead(peripheralId: UUID) {
        guard let central, let peripheral = discoveredPeripherals[peripheralId] else {
            onReadComplete?(peripheralId, nil)
            return
        }
        readingPeripheralId = peripheralId
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func cancelConnection(peripheralId: UUID) {
        if readingPeripheralId == peripheralId {
            readingPeripheralId = nil
        }
        if let peripheral = discoveredPeripherals[peripheralId] {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
    }

    func startAdvertisingService() {
        guard let pm = peripheralManager else { return }
        pm.stopAdvertising()
        pm.removeAllServices()

        let characteristic = CBMutableCharacteristic(
            type: characteristicUUID,
            properties: [.read],
            value: nil, // Dynamic value served in `didReceiveRead` so offset slicing works cleanly
            permissions: [.readable]
        )
        let service = CBMutableService(type: serviceUUID, primary: true)
        service.characteristics = [characteristic]
        pm.add(service)
    }

    func stopAdvertisingService() {
        setReadRecord(nil)
        peripheralManager?.stopAdvertising()
        peripheralManager?.removeAllServices()
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onCentralState?(Self.mapState(central.state))
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let id = peripheral.identifier
        discoveredPeripherals[id] = peripheral
        let serviceDataMap = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]
        let payload = serviceDataMap?[serviceUUID]
        onDiscover?(id, payload)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == readingPeripheralId else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripheral.identifier == readingPeripheralId else { return }
        readingPeripheralId = nil
        onReadComplete?(peripheral.identifier, nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripheral.identifier == readingPeripheralId else { return }
        readingPeripheralId = nil
        onReadComplete?(peripheral.identifier, nil)
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral.identifier == readingPeripheralId else { return }
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            finishRead(peripheral: peripheral, data: nil)
            return
        }
        peripheral.discoverCharacteristics([characteristicUUID], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral.identifier == readingPeripheralId else { return }
        guard error == nil,
              let characteristic = service.characteristics?.first(where: { $0.uuid == characteristicUUID }) else {
            finishRead(peripheral: peripheral, data: nil)
            return
        }
        peripheral.readValue(for: characteristic)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral.identifier == readingPeripheralId,
              characteristic.uuid == characteristicUUID else {
            return
        }
        let data = (error == nil) ? characteristic.value : nil
        finishRead(peripheral: peripheral, data: data)
    }

    private func finishRead(peripheral: CBPeripheral, data: Data?) {
        let id = peripheral.identifier
        readingPeripheralId = nil
        peripheral.delegate = nil
        central?.cancelPeripheralConnection(peripheral)
        onReadComplete?(id, data)
    }

    // MARK: - CBPeripheralManagerDelegate

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        onPeripheralState?(Self.mapState(peripheral.state))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            onAdvertiseResult?("Could not publish Bluetooth service: \(error.localizedDescription)")
            return
        }
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [serviceUUID],
        ])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error {
            onAdvertiseResult?("Could not start Bluetooth advertising: \(error.localizedDescription)")
        } else {
            onAdvertiseResult?(nil)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard request.characteristic.uuid == characteristicUUID else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        recordLock.lock()
        let record = currentReadRecord
        recordLock.unlock()

        guard let record else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        let maxChunk = max(20, request.central.maximumUpdateValueLength)
        switch NearbyJamGATTReadBuffer.slice(record, offset: request.offset, maxChunk: maxChunk) {
        case .data(let chunk):
            request.value = chunk
            peripheral.respond(to: request, withResult: .success)
        case .invalidOffset:
            peripheral.respond(to: request, withResult: .invalidOffset)
        }
    }

    private static func mapState(_ state: CBManagerState) -> NearbyBluetoothState {
        switch state {
        case .unknown: return .unknown
        case .resetting: return .resetting
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        case .poweredOn: return .poweredOn
        @unknown default: return .unknown
        }
    }
}
#endif
