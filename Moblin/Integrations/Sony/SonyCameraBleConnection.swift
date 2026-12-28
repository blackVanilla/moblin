import CoreBluetooth
import Foundation

private let operationTimeout = 10.0

@MainActor
protocol SonyCameraConnection: AnyObject {
    var onNotification: ((CBUUID, Data) -> Void)? { get set }
    var onDisconnected: (() -> Void)? { get set }
    func connect(deviceId: UUID, timeout: Double) async throws
    func disconnect()
    func isConnected() -> Bool
    func maximumWriteLength() -> Int
    func read(_ id: CBUUID, timeout: Double) async throws -> Data
    func write(_ id: CBUUID, _ data: Data) async throws
    func subscribe(_ id: CBUUID, timeout: Double) async throws
    func clearNotifications(_ id: CBUUID)
    func nextNotification(_ id: CBUUID, timeout: Double) async throws -> Data
}

extension SonyCameraConnection {
    func read(_ id: CBUUID) async throws -> Data {
        try await read(id, timeout: operationTimeout)
    }

    func subscribe(_ id: CBUUID) async throws {
        try await subscribe(id, timeout: operationTimeout)
    }

    func nextNotification(_ id: CBUUID) async throws -> Data {
        try await nextNotification(id, timeout: operationTimeout)
    }
}

@MainActor
final class SonyCameraBleConnection: NSObject, SonyCameraConnection {
    private enum Operation: Equatable {
        case powerOn
        case connect
        case discover
        case read(CBUUID)
        case write(CBUUID)
        case subscribe(CBUUID)
        case notification(CBUUID)
    }

    var onNotification: ((CBUUID, Data) -> Void)?
    var onDisconnected: (() -> Void)?
    private var centralManager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var servicesLeft = 0
    private var notifications: [CBUUID: [Data]] = [:]
    private var pending: (operation: Operation, continuation: CheckedContinuation<Data, any Error>)?
    private let timer = MainTimer()

    func connect(deviceId: UUID, timeout: Double) async throws {
        let centralManager = CBCentralManager(delegate: self, queue: .main)
        self.centralManager = centralManager
        if centralManager.state != .poweredOn {
            try await perform(.powerOn) {}
        }
        guard let peripheral = centralManager.retrievePeripherals(withIdentifiers: [deviceId]).first else {
            throw "Sony camera not found"
        }
        self.peripheral = peripheral
        peripheral.delegate = self
        try await perform(.connect, timeout: timeout) {
            centralManager.connect(peripheral)
        }
        try await perform(.discover) {
            peripheral.discoverServices([
                sonyCameraControlServiceId,
                sonyCameraPairingServiceId,
                sonyCameraTunnelServiceId,
            ])
        }
    }

    func disconnect() {
        onNotification = nil
        onDisconnected = nil
        if let peripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        peripheral?.delegate = nil
        centralManager?.delegate = nil
        peripheral = nil
        centralManager = nil
        characteristics.removeAll()
        complete(.failure(CancellationError()))
    }

    func isConnected() -> Bool {
        peripheral?.state == .connected && !characteristics.isEmpty
    }

    func maximumWriteLength() -> Int {
        peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 0
    }

    func read(_ id: CBUUID, timeout: Double) async throws -> Data {
        let characteristic = try getCharacteristic(id)
        return try await perform(.read(id), timeout: timeout) {
            peripheral?.readValue(for: characteristic)
        }
    }

    func write(_ id: CBUUID, _ data: Data) async throws {
        let characteristic = try getCharacteristic(id)
        try await perform(.write(id)) {
            peripheral?.writeValue(data, for: characteristic, type: .withResponse)
        }
    }

    func subscribe(_ id: CBUUID, timeout: Double) async throws {
        let characteristic = try getCharacteristic(id)
        notifications[id] = []
        try await perform(.subscribe(id), timeout: timeout) {
            peripheral?.setNotifyValue(true, for: characteristic)
        }
    }

    func clearNotifications(_ id: CBUUID) {
        notifications[id] = []
    }

    func nextNotification(_ id: CBUUID, timeout: Double) async throws -> Data {
        if let data = notifications[id]?.first {
            notifications[id]?.removeFirst()
            return data
        }
        return try await perform(.notification(id), timeout: timeout) {}
    }

    private func getCharacteristic(_ id: CBUUID) throws -> CBCharacteristic {
        guard let characteristic = characteristics[id] else {
            throw "Sony camera has no characteristic \(id)"
        }
        return characteristic
    }

    @discardableResult
    private func perform(
        _ operation: Operation,
        timeout: Double = operationTimeout,
        start: () -> Void
    ) async throws -> Data {
        guard pending == nil else {
            throw "Sony camera is busy"
        }
        return try await withCheckedThrowingContinuation { continuation in
            pending = (operation, continuation)
            timer.startSingleShot(timeout: timeout) { [weak self] in
                self?.complete(.failure("Sony camera \(operation) timed out"))
            }
            start()
        }
    }

    private func complete(_ operation: Operation, data: Data = Data(), error: (any Error)? = nil) {
        guard pending?.operation == operation else {
            return
        }
        if let error {
            complete(.failure(error))
        } else {
            complete(.success(data))
        }
    }

    private func complete(_ result: Result<Data, any Error>) {
        timer.stop()
        let continuation = pending?.continuation
        pending = nil
        continuation?.resume(with: result)
    }
}

extension SonyCameraBleConnection: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            complete(.powerOn)
        case .unknown, .resetting:
            break
        default:
            complete(.failure("Bluetooth is not available"))
        }
    }

    func centralManager(_: CBCentralManager, didConnect _: CBPeripheral) {
        complete(.connect)
    }

    func centralManager(_: CBCentralManager, didFailToConnect _: CBPeripheral, error: (any Error)?) {
        complete(.connect, error: error ?? "Failed to connect to Sony camera")
    }

    func centralManager(_: CBCentralManager, didDisconnectPeripheral _: CBPeripheral, error: (any Error)?) {
        complete(.failure(error ?? "Sony camera disconnected"))
        onDisconnected?()
    }
}

extension SonyCameraBleConnection: @MainActor CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else {
            complete(.discover, error: error ?? "Sony camera has no known services")
            return
        }
        servicesLeft = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(
        _: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
        }
        servicesLeft -= 1
        if error != nil || servicesLeft == 0 {
            complete(.discover, error: error)
        }
    }

    func peripheral(
        _: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        complete(.subscribe(characteristic.uuid), error: error)
    }

    func peripheral(
        _: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        let id = characteristic.uuid
        let data = characteristic.value ?? Data()
        if pending?.operation == .read(id) {
            complete(.read(id), data: data, error: error)
        } else if error == nil {
            if pending?.operation == .notification(id) {
                complete(.notification(id), data: data)
            } else {
                notifications[id, default: []].append(data)
            }
            onNotification?(id, data)
        }
    }

    func peripheral(
        _: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        complete(.write(characteristic.uuid), error: error)
    }
}
