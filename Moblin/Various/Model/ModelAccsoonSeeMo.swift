import CoreMedia
import Foundation

extension Model {
    func updateAccsoonSeeMoVideoSources() {
        videoSources.accsoonSeeMo = database.accsoonSeeMo.devices.map { device in
            Camera(id: device.id.uuidString, name: device.camera())
        }
    }

    func updateAccsoonSeeMoVideoSourcesAndMics() {
        updateAccsoonSeeMoVideoSources()
        updateAccsoonSeeMoMics()
    }

    func getAccsoonSeeMoDevice(id: UUID) -> SettingsAccsoonSeeMoDevice? {
        database.accsoonSeeMo.devices.first { device in
            device.id == id
        }
    }

    func getAccsoonSeeMoDevice(idString: String) -> SettingsAccsoonSeeMoDevice? {
        database.accsoonSeeMo.devices.first { device in
            idString == device.id.uuidString
        }
    }

    func reloadAccsoonSeeMo() {
        let softwareDecoding = database.ingestsSoftwareVideoDecoding
        let colorRange = stream.colorRange
        if let accsoonSeeMo = ingests.accsoonSeeMo,
           accsoonSeeMo.softwareDecoding == softwareDecoding,
           accsoonSeeMo.colorRange == colorRange
        {
            for cameraId in accsoonSeeMo.getStreamingCameraIds() {
                removeAccsoonSeeMoBuffers(cameraId: cameraId)
                addAccsoonSeeMoBuffers(cameraId: cameraId)
            }
            return
        }
        stopAccsoonSeeMo()
        let accsoonSeeMo = AccsoonSeeMo(softwareDecoding: softwareDecoding,
                                        colorRange: colorRange,
                                        delegate: self)
        ingests.accsoonSeeMo = accsoonSeeMo
        accsoonSeeMo.start()
    }

    func stopAccsoonSeeMo() {
        ingests.accsoonSeeMo?.stop()
        ingests.accsoonSeeMo = nil
    }

    func restartAccsoonSeeMoDevice(device: SettingsAccsoonSeeMoDevice) {
        stopAccsoonSeeMoDevice(device: device)
        ingests.accsoonSeeMo?.startDevice(serialNumber: device.serialNumber,
                                          cameraId: device.id,
                                          latency: device.latencySeconds())
    }

    func stopAccsoonSeeMoDevice(device: SettingsAccsoonSeeMoDevice) {
        ingests.accsoonSeeMo?.stopDevice(serialNumber: device.serialNumber)
    }

    private func addAccsoonSeeMoBuffers(cameraId: UUID) {
        guard let device = getAccsoonSeeMoDevice(id: cameraId) else {
            return
        }
        let camera = device.camera()
        let latency = device.latencySeconds()
        media.addBufferedVideo(cameraId: cameraId, name: camera, latency: latency)
        media.addBufferedAudio(cameraId: cameraId, name: camera, latency: latency)
    }

    private func removeAccsoonSeeMoBuffers(cameraId: UUID) {
        media.removeBufferedVideo(cameraId: cameraId)
        media.removeBufferedAudio(cameraId: cameraId)
    }
}

extension Model: AccsoonSeeMoDelegate {
    func accsoonSeeMoAttached(serialNumber: String) {
        let device = database.accsoonSeeMo.getOrCreateDevice(serialNumber: serialNumber)
        updateAccsoonSeeMoVideoSourcesAndMics()
        ingests.accsoonSeeMo?.startDevice(serialNumber: serialNumber,
                                          cameraId: device.id,
                                          latency: device.latencySeconds())
    }

    func accsoonSeeMoConnected(cameraId: UUID) {
        if let device = getAccsoonSeeMoDevice(id: cameraId) {
            makeToast(title: String(localized: "\(device.camera()) connected"))
        }
        addAccsoonSeeMoBuffers(cameraId: cameraId)
    }

    func accsoonSeeMoDisconnected(cameraId: UUID) {
        if let device = getAccsoonSeeMoDevice(id: cameraId) {
            makeToast(title: String(localized: "\(device.camera()) disconnected"))
        }
        removeAccsoonSeeMoBuffers(cameraId: cameraId)
    }

    nonisolated func accsoonSeeMoOnVideoBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedVideoSampleBuffer(cameraId: cameraId, sampleBuffer: sampleBuffer)
    }

    nonisolated func accsoonSeeMoOnAudioBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedAudioSampleBuffer(cameraId: cameraId, sampleBuffer: sampleBuffer)
    }
}
