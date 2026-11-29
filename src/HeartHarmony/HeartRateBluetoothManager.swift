//
//  HeartRateBluetoothManager.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import Foundation
import CoreBluetooth

final class HeartRateBluetoothManager: NSObject, ObservableObject {
    @Published var statusText = "Not connected"
    @Published var bpm: Int?
    @Published var rrIntervals: [Double] = []
    @Published var hrvMetrics: HRVMetrics?
    @Published var hrvFrequencyMetrics: HRVFrequencyMetrics?
    @Published var hrvNonlinearMetrics: HRVNonlinearMetrics?

    private var centralManager: CBCentralManager!
    private var heartRatePeripheral: CBPeripheral?
    private var restoredPeripherals: [CBPeripheral] = []
    private var reconnectWorkItem: DispatchWorkItem?
    private let processor = HeartRateProcessor()
    private let recording = RecordingController()

    private let heartRateServiceUUID = CBUUID(string: "180D")
    private let heartRateMeasurementUUID = CBUUID(string: "2A37")
    private let restoreIdentifier = "HeartHarmonyHeartRateCentral"
    private let lastPeripheralIdentifierKey = "lastHeartRatePeripheralIdentifier"

    override init() {
        super.init()
        recording.recoverOrphanedSessions()
        centralManager = CBCentralManager(
            delegate: self,
            queue: nil,
            options: centralManagerOptions
        )
    }

    private var centralManagerOptions: [String: Any]? {
        guard bluetoothCentralBackgroundModeEnabled else {
            return nil
        }

        return [
            CBCentralManagerOptionRestoreIdentifierKey: restoreIdentifier
        ]
    }

    private var bluetoothCentralBackgroundModeEnabled: Bool {
        let backgroundModes = Bundle.main.object(
            forInfoDictionaryKey: "UIBackgroundModes"
        ) as? [String]

        return backgroundModes?.contains("bluetooth-central") == true
    }

    private func startAutoConnection() {
        guard centralManager.state == .poweredOn else {
            statusText = "Bluetooth is not ready"
            return
        }

        reconnectWorkItem?.cancel()

        if connectToRestoredPeripheral() {
            return
        }

        if connectToConnectedPeripheral() {
            return
        }

        if connectToLastKnownPeripheral() {
            return
        }

        startScan()
    }

    private func startScan() {
        guard centralManager.state == .poweredOn else {
            statusText = "Bluetooth is not ready"
            return
        }

        guard !centralManager.isScanning else {
            return
        }

        statusText = "Scanning for heart strap..."
        centralManager.scanForPeripherals(
            withServices: [heartRateServiceUUID],
            options: [
                CBCentralManagerScanOptionAllowDuplicatesKey: false
            ]
        )
    }

    func saveUserEvent(eventType: String, label: String) {
        DatabaseManager.shared.insertUserEvent(
            sessionId: recording.currentSessionId,
            eventType: eventType,
            label: label
        )
    }

    /// The log's most recent activity start or stop, in whichever session
    /// recorded it — the fact the UI restores its running-activity banner from.
    ///
    /// Not scoped to `currentSessionId` on purpose: an activity routinely
    /// outlives the session it began in, because a strap dropout ends that
    /// session and reconnecting opens a new one, and it may have been logged
    /// with no session at all.
    ///
    /// Ordered behind any pending `saveUserEvent` write, which shares the
    /// database's serial queue, so this never reads a stale answer.
    func latestActivityEvent() -> UserEvent? {
        DatabaseManager.shared.fetchLatestUserEvent(
            ofTypes: TrackedActivity.activityEventTypes
        )
    }

    private func connectToRestoredPeripheral() -> Bool {
        guard let peripheral = restoredPeripherals.first else {
            return false
        }

        restoredPeripherals.removeAll()
        connect(peripheral, status: "Restoring heart strap connection...")
        return true
    }

    private func connectToConnectedPeripheral() -> Bool {
        let connectedPeripherals = centralManager.retrieveConnectedPeripherals(
            withServices: [heartRateServiceUUID]
        )

        guard let peripheral = connectedPeripherals.first else {
            return false
        }

        connect(peripheral, status: "Connecting to heart strap...")
        return true
    }

    private func connectToLastKnownPeripheral() -> Bool {
        guard let uuidString = UserDefaults.standard.string(
            forKey: lastPeripheralIdentifierKey
        ),
              let uuid = UUID(uuidString: uuidString) else {
            return false
        }

        let peripherals = centralManager.retrievePeripherals(
            withIdentifiers: [uuid]
        )

        guard let peripheral = peripherals.first else {
            return false
        }

        connect(peripheral, status: "Reconnecting to heart strap...")
        return true
    }

    private func connect(_ peripheral: CBPeripheral, status: String) {
        heartRatePeripheral = peripheral
        heartRatePeripheral?.delegate = self
        saveLastPeripheral(peripheral)
        centralManager.stopScan()

        switch peripheral.state {
        case .connected:
            handleConnectedPeripheral(peripheral)

        case .connecting:
            statusText = status

        default:
            statusText = status
            centralManager.connect(peripheral, options: nil)
        }
    }

    private func handleConnectedPeripheral(_ peripheral: CBPeripheral) {
        reconnectWorkItem?.cancel()
        centralManager.stopScan()

        heartRatePeripheral = peripheral
        heartRatePeripheral?.delegate = self
        saveLastPeripheral(peripheral)

        statusText = "Connected to \(peripheral.name ?? "heart strap")"

        if recording.startIfNeeded() {
            processor.reset()
            hrvMetrics = nil
            hrvFrequencyMetrics = nil
            hrvNonlinearMetrics = nil
        }

        if let services = peripheral.services,
           let heartRateService = services.first(where: { $0.uuid == heartRateServiceUUID }) {
            peripheral.discoverCharacteristics(
                [heartRateMeasurementUUID],
                for: heartRateService
            )
        } else {
            peripheral.discoverServices([heartRateServiceUUID])
        }
    }

    private func saveLastPeripheral(_ peripheral: CBPeripheral) {
        UserDefaults.standard.set(
            peripheral.identifier.uuidString,
            forKey: lastPeripheralIdentifierKey
        )
    }

    private func endCurrentSession() {
        recording.end()
    }

    private func scheduleReconnect() {
        guard centralManager.state == .poweredOn else {
            return
        }

        reconnectWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            self?.startAutoConnection()
        }

        reconnectWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 2,
            execute: workItem
        )
    }
}

extension HeartRateBluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        print("Bluetooth state updated: \(central.state.rawValue)")

        switch central.state {
        case .poweredOn:
            print("Bluetooth is ON")
            statusText = "Bluetooth ready"
            startAutoConnection()

        case .poweredOff:
            print("Bluetooth is OFF")
            statusText = "Bluetooth is off"
            endCurrentSession()

        case .unauthorized:
            print("Bluetooth unauthorized")
            statusText = "Bluetooth permission denied"
            endCurrentSession()

        case .unsupported:
            print("Bluetooth unsupported")
            statusText = "Bluetooth unsupported"
            endCurrentSession()

        default:
            print("Bluetooth not ready")
            statusText = "Bluetooth not ready"
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        willRestoreState dict: [String : Any]
    ) {
        guard let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }

        restoredPeripherals = peripherals

        for peripheral in peripherals {
            peripheral.delegate = self
            saveLastPeripheral(peripheral)
        }

        statusText = "Restoring heart strap connection..."

        if central.state == .poweredOn {
            startAutoConnection()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String : Any],
        rssi RSSI: NSNumber
    ) {
        print("Name:", peripheral.name ?? "Unknown")
        print("Services:", advertisementData[CBAdvertisementDataServiceUUIDsKey] ?? "No services")

        statusText = "Found: \(peripheral.name ?? "Unknown")"

        connect(peripheral, status: "Connecting...")
    }

    func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        handleConnectedPeripheral(peripheral)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        statusText = "Disconnected. Reconnecting..."
        bpm = nil
        rrIntervals = []
        hrvMetrics = nil
        hrvFrequencyMetrics = nil
        hrvNonlinearMetrics = nil
        processor.reset()

        endCurrentSession()
        scheduleReconnect()
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        statusText = "Connection failed. Retrying..."
        scheduleReconnect()
    }
}

extension HeartRateBluetoothManager: CBPeripheralDelegate {
    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: Error?
    ) {
        guard let services = peripheral.services else { return }

        for service in services where service.uuid == heartRateServiceUUID {
            peripheral.discoverCharacteristics(
                [heartRateMeasurementUUID],
                for: service
            )
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard let characteristics = service.characteristics else { return }

        for characteristic in characteristics where characteristic.uuid == heartRateMeasurementUUID {
            statusText = "Subscribed to heart rate"
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic.uuid == heartRateMeasurementUUID,
              let data = characteristic.value else {
            return
        }

        let measurement = HeartRateMeasurement.parse(data)
        let output = processor.process(measurement, sessionId: recording.currentSessionId)

        bpm = output.bpm
        rrIntervals = output.rrIntervals
        hrvMetrics = output.hrvMetrics
        hrvFrequencyMetrics = output.hrvFrequencyMetrics
        hrvNonlinearMetrics = output.hrvNonlinearMetrics
    }
}
