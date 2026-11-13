import CoreMedia
@preconcurrency import ExternalAccessory

let accsoonSeeMoQueue = DispatchQueue(label: "com.eerimoq.moblin.accsoon-seemo")

protocol AccsoonSeeMoDelegate: AnyObject {
    @MainActor func accsoonSeeMoAttached(serialNumber: String)
    @MainActor func accsoonSeeMoConnected(cameraId: UUID)
    @MainActor func accsoonSeeMoDisconnected(cameraId: UUID)
    func accsoonSeeMoOnVideoBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer)
    func accsoonSeeMoOnAudioBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer)
}

class AccsoonSeeMo: @unchecked Sendable {
    let softwareDecoding: Bool
    let colorRange: SettingsStreamColorRange
    private weak var delegate: (any AccsoonSeeMoDelegate)?
    private var observers: [any NSObjectProtocol] = []
    private var accessories: [String: EAAccessory] = [:]
    private var devices: [String: AccsoonSeeMoDevice] = [:]
    private var streamingCameraIds: Set<UUID> = []

    init(softwareDecoding: Bool, colorRange: SettingsStreamColorRange, delegate: any AccsoonSeeMoDelegate) {
        self.softwareDecoding = softwareDecoding
        self.colorRange = colorRange
        self.delegate = delegate
    }

    @MainActor
    func start() {
        logger.debug("accsoon-seemo: Start")
        EAAccessoryManager.shared().registerForLocalNotifications()
        let center = NotificationCenter.default
        for name in [Notification.Name.EAAccessoryDidConnect, .EAAccessoryDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateAccessories()
                }
            })
        }
        updateAccessories()
    }

    @MainActor
    func stop() {
        logger.debug("accsoon-seemo: Stop")
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        EAAccessoryManager.shared().unregisterForLocalNotifications()
        for serialNumber in devices.keys {
            stopDevice(serialNumber: serialNumber)
        }
        accessories.removeAll()
    }

    @MainActor
    func startDevice(serialNumber: String, cameraId: UUID, latency: Double) {
        guard let accessory = accessories[serialNumber], devices[serialNumber] == nil else {
            return
        }
        let device = AccsoonSeeMoDevice(accessory: accessory,
                                        cameraId: cameraId,
                                        latency: latency,
                                        softwareDecoding: softwareDecoding,
                                        colorRange: colorRange,
                                        delegate: self)
        devices[serialNumber] = device
        device.start()
    }

    @MainActor
    func stopDevice(serialNumber: String) {
        guard let device = devices.removeValue(forKey: serialNumber) else {
            return
        }
        device.stop()
        setStreaming(cameraId: device.cameraId, streaming: false)
    }

    @MainActor
    func isAnyDeviceAttached() -> Bool {
        !accessories.isEmpty
    }

    @MainActor
    func getStreamingCameraIds() -> Set<UUID> {
        streamingCameraIds
    }

    @MainActor
    func updateStats() -> [BitrateStatsInstant] {
        devices.values.compactMap { device in
            let stats = device.updateStats()
            return streamingCameraIds.contains(device.cameraId) ? stats : nil
        }
    }

    @MainActor
    private func updateAccessories() {
        var attachedAccessories: [String: EAAccessory] = [:]
        for accessory in EAAccessoryManager.shared().connectedAccessories
            where accessory.protocolStrings.contains(accsoonSeeMoAccessoryProtocol)
        {
            attachedAccessories[accsoonSeeMoSerialNumber(accessory: accessory)] = accessory
        }
        for (serialNumber, accessory) in accessories
            where attachedAccessories[serialNumber]?.connectionID != accessory.connectionID
        {
            logger.info("accsoon-seemo: Detached \(serialNumber)")
            accessories.removeValue(forKey: serialNumber)
            stopDevice(serialNumber: serialNumber)
        }
        for serialNumber in attachedAccessories.keys.sorted() where accessories[serialNumber] == nil {
            logger.info("accsoon-seemo: Attached \(serialNumber)")
            accessories[serialNumber] = attachedAccessories[serialNumber]
            delegate?.accsoonSeeMoAttached(serialNumber: serialNumber)
        }
    }

    @MainActor
    private func handleDeviceStreaming(device: AccsoonSeeMoDevice, streaming: Bool) {
        guard devices.values.contains(where: { $0 === device }) else {
            return
        }
        setStreaming(cameraId: device.cameraId, streaming: streaming)
    }

    @MainActor
    private func setStreaming(cameraId: UUID, streaming: Bool) {
        if streaming {
            guard streamingCameraIds.insert(cameraId).inserted else {
                return
            }
            delegate?.accsoonSeeMoConnected(cameraId: cameraId)
        } else {
            guard streamingCameraIds.remove(cameraId) != nil else {
                return
            }
            delegate?.accsoonSeeMoDisconnected(cameraId: cameraId)
        }
    }
}

extension AccsoonSeeMo: AccsoonSeeMoDeviceDelegate {
    func accsoonSeeMoDeviceStreaming(device: AccsoonSeeMoDevice, streaming: Bool) {
        DispatchQueue.main.async {
            self.handleDeviceStreaming(device: device, streaming: streaming)
        }
    }

    func accsoonSeeMoDeviceOnVideoBuffer(device: AccsoonSeeMoDevice, _ sampleBuffer: CMSampleBuffer) {
        delegate?.accsoonSeeMoOnVideoBuffer(cameraId: device.cameraId, sampleBuffer)
    }

    func accsoonSeeMoDeviceOnAudioBuffer(device: AccsoonSeeMoDevice, _ sampleBuffer: CMSampleBuffer) {
        delegate?.accsoonSeeMoOnAudioBuffer(cameraId: device.cameraId, sampleBuffer)
    }
}

private func accsoonSeeMoSerialNumber(accessory: EAAccessory) -> String {
    if accessory.serialNumber.isEmpty {
        String(accessory.connectionID)
    } else {
        accessory.serialNumber
    }
}
