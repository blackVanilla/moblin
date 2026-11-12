import CoreMedia
import Foundation

extension Model {
    func isAccsoonSeeMoCamera(cameraId: CameraId) -> Bool {
        cameraId == accsoonSeeMoCameraId.uuidString
    }

    func updateAccsoonSeeMoVideoSources() {
        if ingests.accsoonSeeMoAttached {
            videoSources.accsoonSeeMo = [
                Camera(id: accsoonSeeMoCameraId.uuidString, name: accsoonSeeMoCameraName),
            ]
        } else {
            videoSources.accsoonSeeMo = []
        }
    }

    func updateAccsoonSeeMoVideoSourcesAndMics() {
        updateAccsoonSeeMoVideoSources()
        updateAccsoonSeeMoMics()
    }

    func reloadAccsoonSeeMo() {
        stopAccsoonSeeMo()
        let accsoonSeeMo = AccsoonSeeMo(latency: database.accsoonSeeMo.latencySeconds(),
                                        softwareDecoding: database.ingestsSoftwareVideoDecoding,
                                        colorRange: stream.colorRange,
                                        delegate: self)
        accsoonSeeMo.start()
        ingests.accsoonSeeMo = accsoonSeeMo
    }

    func stopAccsoonSeeMo() {
        ingests.accsoonSeeMo?.stop()
        ingests.accsoonSeeMo = nil
        media.removeBufferedVideo(cameraId: accsoonSeeMoCameraId)
        media.removeBufferedAudio(cameraId: accsoonSeeMoCameraId)
        setAccsoonSeeMoAttached(value: false)
    }

    private func setAccsoonSeeMoAttached(value: Bool) {
        guard value != ingests.accsoonSeeMoAttached else {
            return
        }
        ingests.accsoonSeeMoAttached = value
        updateAccsoonSeeMoVideoSourcesAndMics()
    }
}

extension Model: AccsoonSeeMoDelegate {
    nonisolated func accsoonSeeMoAttached() {
        DispatchQueue.main.async {
            guard self.ingests.accsoonSeeMo != nil else {
                return
            }
            self.setAccsoonSeeMoAttached(value: true)
        }
    }

    nonisolated func accsoonSeeMoDetached() {
        DispatchQueue.main.async {
            self.setAccsoonSeeMoAttached(value: false)
        }
    }

    nonisolated func accsoonSeeMoConnected() {
        DispatchQueue.main.async {
            guard self.ingests.accsoonSeeMo != nil else {
                return
            }
            self.makeToast(title: String(localized: "\(accsoonSeeMoCameraName) connected"))
            let latency = self.database.accsoonSeeMo.latencySeconds()
            self.media.addBufferedVideo(cameraId: accsoonSeeMoCameraId,
                                        name: accsoonSeeMoCameraName,
                                        latency: latency)
            self.media.addBufferedAudio(cameraId: accsoonSeeMoCameraId,
                                        name: accsoonSeeMoCameraName,
                                        latency: latency)
        }
    }

    nonisolated func accsoonSeeMoDisconnected() {
        DispatchQueue.main.async {
            self.makeToast(title: String(localized: "\(accsoonSeeMoCameraName) disconnected"))
            self.media.removeBufferedVideo(cameraId: accsoonSeeMoCameraId)
            self.media.removeBufferedAudio(cameraId: accsoonSeeMoCameraId)
        }
    }

    nonisolated func accsoonSeeMoOnVideoBuffer(_ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedVideoSampleBuffer(cameraId: accsoonSeeMoCameraId, sampleBuffer: sampleBuffer)
    }

    nonisolated func accsoonSeeMoOnAudioBuffer(_ sampleBuffer: CMSampleBuffer) {
        media.appendBufferedAudioSampleBuffer(cameraId: accsoonSeeMoCameraId, sampleBuffer: sampleBuffer)
    }
}
