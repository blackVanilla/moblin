import CoreMedia
import Foundation

extension Model {
    func startSonyCameraLiveStream(device: SettingsSonyCamera) {
        guard device.canStartLive() else {
            return
        }
        device.isStarted = true
        startSonyCameraLiveStreamInternal(device: device)
    }

    func stopSonyCameraLiveStream(device: SettingsSonyCamera) {
        device.isStarted = false
        device.autoRestartStreamTimer.stop()
        sonyCameraDevices[device.id]?.stopLiveStream()
    }

    func readSonyCameraUrl(device: SettingsSonyCamera) {
        guard let deviceId = device.bluetoothPeripheralId, !device.isStarted else {
            return
        }
        getSonyCameraDevice(device: device).readUrl(deviceId: deviceId)
    }

    func removeSonyCameras(offsets: IndexSet) {
        for offset in offsets {
            let device = database.sonyCameras.devices[offset]
            stopSonyCameraLiveStream(device: device)
            sonyCameraDevices.removeValue(forKey: device.id)
        }
        database.sonyCameras.devices.remove(atOffsets: offsets)
    }

    func autoStartSonyCameras() {
        for device in database.sonyCameras.devices where device.isStarted {
            startSonyCameraLiveStream(device: device)
        }
    }

    func reloadSonyCamerasAfterSettingsImport() {
        for (deviceId, sonyCameraDevice) in sonyCameraDevices
            where !database.sonyCameras.devices.contains(where: { $0.id == deviceId })
        {
            sonyCameraDevice.stopLiveStream()
            sonyCameraDevices.removeValue(forKey: deviceId)
        }
        autoStartSonyCameras()
        reloadSonyCameraUsb()
    }

    func restartSonyCameraLiveStreamIfNeededAfterDelay(device: SettingsSonyCamera) {
        guard device.autoRestartStream, device.isStarted else {
            return
        }
        device.autoRestartStreamTimer.startSingleShot(timeout: 5) { [weak self, weak device] in
            guard let self, let device, device.autoRestartStream, device.isStarted else {
                return
            }
            startSonyCameraLiveStreamInternal(device: device)
        }
    }

    func markSonyCameraIsStreamingIfNeeded(rtmpServerStreamId: UUID) {
        for device in database.sonyCameras.devices where device.serverRtmpStreamId == rtmpServerStreamId {
            device.autoRestartStreamTimer.stop()
        }
    }

    func isSonyCameraStreamingToThisDevice(device: SettingsSonyCamera) -> Bool {
        isSonyCameraStreamingToMoblin(
            url: device.url,
            addresses: statusOther.ipStatuses.map { $0.ipType.formatAddress($0.ip) }
                + [personalHotspotLocalAddress],
            port: database.rtmpServer.port
        )
    }

    private func startSonyCameraLiveStreamInternal(device: SettingsSonyCamera) {
        guard let deviceId = device.bluetoothPeripheralId else {
            return
        }
        getSonyCameraDevice(device: device).startLiveStream(
            deviceId: deviceId,
            settings: device.streamSettings()
        )
    }

    private func getSonyCameraDevice(device: SettingsSonyCamera) -> SonyCameraDevice {
        if let sonyCameraDevice = sonyCameraDevices[device.id] {
            return sonyCameraDevice
        }
        let sonyCameraDevice = SonyCameraDevice()
        sonyCameraDevice.delegate = self
        sonyCameraDevices[device.id] = sonyCameraDevice
        return sonyCameraDevice
    }

    private func getSonyCameraSettings(_ sonyCameraDevice: SonyCameraDevice) -> SettingsSonyCamera? {
        database.sonyCameras.devices.first { sonyCameraDevices[$0.id] === sonyCameraDevice }
    }
}

extension Model: SonyCameraDeviceDelegate {
    func sonyCameraDeviceState(_ sonyCameraDevice: SonyCameraDevice, state: SonyCameraDeviceState) {
        guard let device = getSonyCameraSettings(sonyCameraDevice) else {
            return
        }
        device.state = state
        switch state {
        case .pairing:
            makeToast(
                title: String(localized: "Pairing with \(device.name)"),
                subTitle: String(localized: "Open the Bluetooth pairing screen on the camera")
            )
        case .streaming:
            makeToast(title: String(localized: "\(device.name) is streaming"))
        case .pairingFailed:
            makeErrorToast(
                title: String(localized: "Failed to pair with \(device.name)"),
                subTitle: String(localized: "Open the Bluetooth pairing screen on the camera")
            )
        case .failed:
            if device.isStarted {
                makeErrorToast(
                    title: String(localized: "\(device.name) failed to stream"),
                    subTitle: String(localized: "Make sure the camera is on and connected to WiFi")
                )
                restartSonyCameraLiveStreamIfNeededAfterDelay(device: device)
            } else {
                makeErrorToast(title: String(localized: "Failed to connect to \(device.name)"))
            }
        default:
            break
        }
    }

    func sonyCameraDeviceUrl(_ sonyCameraDevice: SonyCameraDevice, url: String) {
        getSonyCameraSettings(sonyCameraDevice)?.url = url
    }

    func sonyCameraDeviceBattery(_ sonyCameraDevice: SonyCameraDevice, percentage: Int) {
        getSonyCameraSettings(sonyCameraDevice)?.batteryPercentage = percentage
    }
}

private let sonyUsbCameraLatency = 0.2

extension Model {
    func reloadSonyCameraUsb() {
        stopSonyCameraUsb()
        updateSonyUsbVideoSources()
        guard database.sonyCameras.usbEnabled else {
            return
        }
        sonyCameraUsb.delegate = self
        sonyCameraUsb.start(liveView: database.sonyCameras.usbVideo, latency: sonyUsbCameraLatency)
    }

    func stopSonyCameraUsb() {
        sonyCameraUsb.stop()
    }

    func updateSonyUsbVideoSources() {
        let sonyCameras = database.sonyCameras
        videoSources.sonyUsb = sonyCameras.usbEnabled && sonyCameras.usbVideo ? [
            Camera(id: sonyUsbCameraId.uuidString, name: String(localized: "Sony camera (USB)")),
        ] : []
    }
}

extension Model: SonyCameraUsbDelegate {
    func sonyCameraUsbState(state: SonyCameraUsbState) {
        sonyCameraUsbProvider.state = state
    }

    func sonyCameraUsbProperties(properties: SonyCameraProperties) {
        sonyCameraUsbProvider.properties = properties
    }

    func sonyCameraUsbVideoStarted() {
        media.addBufferedVideo(
            cameraId: sonyUsbCameraId,
            name: String(localized: "Sony camera (USB)"),
            latency: sonyUsbCameraLatency
        )
    }

    func sonyCameraUsbVideoStopped() {
        media.removeBufferedVideo(cameraId: sonyUsbCameraId)
    }

    nonisolated func sonyCameraUsbOnVideoBuffer(_ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedVideoSampleBuffer(cameraId: sonyUsbCameraId, sampleBuffer: sampleBuffer)
    }
}
