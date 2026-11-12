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
        stopAccsoonSeeMo()
        let accsoonSeeMo = AccsoonSeeMo(softwareDecoding: database.ingestsSoftwareVideoDecoding,
                                        colorRange: stream.colorRange,
                                        delegate: self)
        ingests.accsoonSeeMo = accsoonSeeMo
        accsoonSeeMo.start()
    }

    func stopAccsoonSeeMo() {
        ingests.accsoonSeeMo?.stop()
        ingests.accsoonSeeMo = nil
        for device in database.accsoonSeeMo.devices {
            media.removeBufferedVideo(cameraId: device.id)
            media.removeBufferedAudio(cameraId: device.id)
        }
    }

    private func handleAccsoonSeeMoAttached(serialNumber: String) {
        guard let accsoonSeeMo = ingests.accsoonSeeMo else {
            return
        }
        let device = database.accsoonSeeMo.getOrCreateDevice(serialNumber: serialNumber)
        updateAccsoonSeeMoVideoSourcesAndMics()
        accsoonSeeMo.startDevice(serialNumber: serialNumber,
                                 cameraId: device.id,
                                 latency: device.latencySeconds())
    }
}

extension Model: AccsoonSeeMoDelegate {
    nonisolated func accsoonSeeMoAttached(serialNumber: String) {
        DispatchQueue.main.async {
            self.handleAccsoonSeeMoAttached(serialNumber: serialNumber)
        }
    }

    nonisolated func accsoonSeeMoConnected(cameraId: UUID) {
        DispatchQueue.main.async {
            guard self.ingests.accsoonSeeMo != nil,
                  let device = self.getAccsoonSeeMoDevice(id: cameraId)
            else {
                return
            }
            let camera = device.camera()
            self.makeToast(title: String(localized: "\(camera) connected"))
            let latency = device.latencySeconds()
            self.media.addBufferedVideo(cameraId: cameraId, name: camera, latency: latency)
            self.media.addBufferedAudio(cameraId: cameraId, name: camera, latency: latency)
        }
    }

    nonisolated func accsoonSeeMoDisconnected(cameraId: UUID) {
        DispatchQueue.main.async {
            guard let device = self.getAccsoonSeeMoDevice(id: cameraId) else {
                return
            }
            self.makeToast(title: String(localized: "\(device.camera()) disconnected"))
            self.media.removeBufferedVideo(cameraId: cameraId)
            self.media.removeBufferedAudio(cameraId: cameraId)
        }
    }

    nonisolated func accsoonSeeMoOnVideoBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedVideoSampleBuffer(cameraId: cameraId, sampleBuffer: sampleBuffer)
    }

    nonisolated func accsoonSeeMoOnAudioBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedAudioSampleBuffer(cameraId: cameraId, sampleBuffer: sampleBuffer)
    }
}
