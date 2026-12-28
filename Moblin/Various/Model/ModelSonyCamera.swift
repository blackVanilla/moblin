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
        sonyCameraDevices[device.id]?.stopLiveStream(turnOffStreamingMode: device.turnOffStreamingMode)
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
            sonyCameraDevice.stopLiveStream(turnOffStreamingMode: true)
            sonyCameraDevices.removeValue(forKey: deviceId)
        }
        autoStartSonyCameras()
        reloadSonyCameraUsb()
    }

    func restartSonyCameraLiveStreamIfNeededAfterDelay(device: SettingsSonyCamera) {
        guard device.autoRestartStream, device.isStarted else {
            return
        }
        startSonyCameraRestartTimer(device: device, timeout: 5)
    }

    private func startSonyCameraRestartTimer(device: SettingsSonyCamera, timeout: Double) {
        device.autoRestartStreamTimer.startSingleShot(timeout: timeout) { [weak self, weak device] in
            guard let self, let device, device.isStarted else {
                return
            }
            startSonyCameraLiveStreamInternal(device: device)
        }
    }

    func markSonyCameraIsStreamingIfNeeded(rtmpServerStreamId: UUID) {
        for device in database.sonyCameras.devices
            where device.isStreamingTo(rtmpServerStreamId: rtmpServerStreamId)
        {
            device.autoRestartStreamTimer.stop()
        }
    }

    func sonyCameraDestination(device: SettingsSonyCamera, address: String?) -> SonyCameraDestination? {
        switch device.urlType {
        case .server:
            guard let address = address ?? automaticSonyCameraServerAddress() else {
                return nil
            }
            return serverSonyCameraDestination(device: device, address: address)
        case .custom:
            return device.customDestination()
        }
    }

    private func serverSonyCameraDestination(
        device: SettingsSonyCamera,
        address: String
    ) -> SonyCameraDestination? {
        switch device.serverProtocol {
        case .rtmp:
            guard let stream = getRtmpStream(id: device.serverRtmpStreamId) else {
                return nil
            }
            return SonyCameraDestination(
                url: "rtmp://\(address):\(database.rtmpServer.port)\(rtmpServerApp)",
                streamKey: stream.streamKey
            )
        case .srt:
            guard let stream = getSrtlaStream(id: device.serverSrtStreamId) else {
                return nil
            }
            return SonyCameraDestination(
                url: "srt://\(address)",
                port: stream.srtPort ?? database.srtlaServer.srtPort,
                latency: device.srtLatency,
                streamKey: stream.streamId
            )
        }
    }

    private func automaticSonyCameraServerAddress() -> String? {
        statusOther.ipStatuses
            .first { $0.interfaceType == .wifi && $0.ipType == .ipv4 }
            .map { $0.ipType.formatAddress($0.ip) }
    }

    private func startSonyCameraLiveStreamInternal(device: SettingsSonyCamera) {
        guard let deviceId = device.bluetoothPeripheralId else {
            return
        }
        guard let destination = sonyCameraDestination(device: device, address: device.serverAddress) else {
            startSonyCameraRestartTimer(device: device, timeout: 3)
            return
        }
        getSonyCameraDevice(device: device).startLiveStream(
            deviceId: deviceId,
            settings: device.streamSettings(destination: destination)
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
        let previousState = device.state
        device.state = state
        switch state {
        case .streaming, .failed, .refusingToStream:
            writeFileLogToFile()
            flushFileLogToFile()
        default:
            break
        }
        switch state {
        case .pairing:
            makeToast(
                title: String(localized: "Pairing with \(device.name)"),
                subTitle: String(localized: "Open the Bluetooth pairing screen on the camera")
            )
        case .waitingForWifiOff:
            makeToast(
                title: String(localized: "Turn off WiFi on \(device.name)"),
                subTitle: String(localized: "The camera only accepts new settings when its WiFi is off")
            )
        case .waitingForWifiOn:
            makeToast(
                title: String(localized: "Turn on WiFi on \(device.name)"),
                subTitle: String(localized: "The live stream starts when the camera is connected")
            )
        case let .refusingToStream(reason):
            makeToast(
                title: String(localized: "\(device.name) refuses to stream"),
                subTitle: reason.toString()
            )
        case .streaming:
            makeToast(title: String(localized: "\(device.name) is streaming"))
        case .pairingFailed:
            makeErrorToast(
                title: String(localized: "Failed to pair with \(device.name)"),
                subTitle: String(localized: "Open the Bluetooth pairing screen on the camera")
            )
            device.isStarted = false
        case .failed:
            if device.isStarted {
                makeErrorToast(
                    title: String(localized: "\(device.name) failed to stream"),
                    subTitle: String(localized: "Make sure the camera is on and connected to WiFi")
                )
                device.isStarted = device.autoRestartStream
                if previousState == .startingStream, device.writtenStreamKey == nil {
                    device.rewriteDestination = true
                }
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

    func sonyCameraDeviceStreamKeyWritten(_ sonyCameraDevice: SonyCameraDevice, streamKey: String) {
        guard let device = getSonyCameraSettings(sonyCameraDevice) else {
            return
        }
        device.writtenStreamKey = streamKey
        device.rewriteDestination = false
        storeSettings()
    }

    func sonyCameraDeviceSettingsRejected(_ sonyCameraDevice: SonyCameraDevice) {
        guard let device = getSonyCameraSettings(sonyCameraDevice) else {
            return
        }
        makeErrorToast(
            title: String(localized: "\(device.name) rejected the stream settings"),
            subTitle: String(localized: "It streams with the settings in the camera")
        )
    }

    func sonyCameraDeviceBattery(_ sonyCameraDevice: SonyCameraDevice, percentage: Int) {
        getSonyCameraSettings(sonyCameraDevice)?.batteryPercentage = percentage
    }

    func sonyCameraDeviceNetwork(_ sonyCameraDevice: SonyCameraDevice, network: SonyCameraNetwork) {
        guard let device = getSonyCameraSettings(sonyCameraDevice), device.network != network else {
            return
        }
        device.network = network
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
