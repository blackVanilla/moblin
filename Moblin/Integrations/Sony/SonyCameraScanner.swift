import CoreBluetooth
import Foundation

struct SonyCameraDiscoveredDevice {
    let peripheral: CBPeripheral
    let name: String
}

@MainActor
final class SonyCameraScanner: NSObject, ObservableObject {
    static let shared = SonyCameraScanner()
    @Published var discoveredDevices: [SonyCameraDiscoveredDevice] = []
    private var centralManager: CBCentralManager?

    func startScanningForDevices() {
        discoveredDevices = []
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func stopScanningForDevices() {
        centralManager?.stopScan()
        centralManager = nil
    }
}

extension SonyCameraScanner: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            return
        }
        central.scanForPeripherals(withServices: nil)
    }

    func centralManager(
        _: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi _: NSNumber
    ) {
        guard let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              isSonyCamera(manufacturerData: manufacturerData),
              !discoveredDevices.contains(where: { $0.peripheral.identifier == peripheral.identifier })
        else {
            return
        }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name
            ?? String(localized: "Unknown")
        logger.info("sony-camera-scanner: Found \(name)")
        discoveredDevices.append(.init(peripheral: peripheral, name: name))
    }
}
