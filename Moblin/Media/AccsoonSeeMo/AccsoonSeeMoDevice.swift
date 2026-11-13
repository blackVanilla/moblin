import CoreMedia
@preconcurrency import ExternalAccessory

protocol AccsoonSeeMoDeviceDelegate: AnyObject {
    func accsoonSeeMoDeviceStreaming(device: AccsoonSeeMoDevice, streaming: Bool)
    func accsoonSeeMoDeviceOnVideoBuffer(device: AccsoonSeeMoDevice, _ sampleBuffer: CMSampleBuffer)
    func accsoonSeeMoDeviceOnAudioBuffer(device: AccsoonSeeMoDevice, _ sampleBuffer: CMSampleBuffer)
}

class AccsoonSeeMoDevice: @unchecked Sendable {
    let cameraId: UUID
    private let accessory: EAAccessory
    private let latency: Double
    private let softwareDecoding: Bool
    private let colorRange: SettingsStreamColorRange
    private weak var delegate: (any AccsoonSeeMoDeviceDelegate)?
    private let bitrateStats = Atomic(BitrateStats())
    private let retryTimer = SimpleTimer(queue: accsoonSeeMoQueue)
    private let periodicTimer = SimpleTimer(queue: accsoonSeeMoQueue)
    private var started = false
    private var connection: AccsoonSeeMoConnection?
    private var seeMoProtocol = AccsoonSeeMoProtocol()
    private var streaming = false
    private var latestVideoTime: ContinuousClock.Instant?
    private var clock: AccsoonSeeMoClock
    private var videoDecoder: AccsoonSeeMoVideoDecoder?
    private var audioDecoder = AccsoonSeeMoAudioDecoder()

    init(accessory: EAAccessory,
         cameraId: UUID,
         latency: Double,
         softwareDecoding: Bool,
         colorRange: SettingsStreamColorRange,
         delegate: any AccsoonSeeMoDeviceDelegate)
    {
        self.accessory = accessory
        self.cameraId = cameraId
        self.latency = latency
        self.softwareDecoding = softwareDecoding
        self.colorRange = colorRange
        self.delegate = delegate
        clock = AccsoonSeeMoClock(latency: latency)
    }

    func start() {
        accsoonSeeMoQueue.async {
            self.started = true
            self.openConnection()
        }
    }

    func stop() {
        accsoonSeeMoQueue.async {
            self.started = false
            self.retryTimer.stop()
            self.closeConnection()
        }
    }

    func updateStats() -> BitrateStatsInstant {
        bitrateStats.mutate { $0.update() }
    }

    private func openConnection() {
        guard started, connection == nil else {
            return
        }
        guard let connection = AccsoonSeeMoConnection(accessory: accessory) else {
            openConnectionSoon()
            return
        }
        logger.info("""
        accsoon-seemo: Connecting to \(accessory.name) \(accessory.serialNumber) \
        \(accessory.firmwareRevision)
        """)
        resetMedia()
        seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = self
        self.connection = connection
        connection.delegate = self
        connection.start()
        periodicTimer.startPeriodic(interval: 1) { [weak self] in
            self?.handlePeriodicTimer()
        }
    }

    private func openConnectionSoon() {
        retryTimer.startSingleShot(timeout: 1) { [weak self] in
            self?.openConnection()
        }
    }

    private func closeConnection() {
        guard let connection else {
            return
        }
        logger.info("accsoon-seemo: Disconnecting from \(accessory.serialNumber)")
        periodicTimer.stop()
        seeMoProtocol.disconnect()
        connection.stop(delay: 0.15)
        self.connection = nil
        setStreaming(value: false)
    }

    private func handlePeriodicTimer() {
        seeMoProtocol.keepAlive()
        if streaming, let latestVideoTime, latestVideoTime.duration(to: .now) > .seconds(2) {
            logger.info("accsoon-seemo: No video")
            setStreaming(value: false)
        }
    }

    private func setStreaming(value: Bool) {
        guard value != streaming else {
            return
        }
        streaming = value
        if !streaming {
            resetMedia()
        }
        delegate?.accsoonSeeMoDeviceStreaming(device: self, streaming: streaming)
    }

    private func resetMedia() {
        videoDecoder?.stop()
        let videoDecoder = AccsoonSeeMoVideoDecoder(softwareDecoding: softwareDecoding,
                                                    colorRange: colorRange)
        videoDecoder.delegate = self
        self.videoDecoder = videoDecoder
        audioDecoder = AccsoonSeeMoAudioDecoder()
        clock = AccsoonSeeMoClock(latency: latency)
    }

    private func makeVideoPresentationTimeStamp(timestamp: UInt64) -> CMTime {
        let now = currentPresentationTimeStamp().seconds
        return CMTime(seconds: clock.videoPresentationTimeStamp(timestamp: timestamp, now: now))
    }

    private func makeAudioPresentationTimeStamp(timestamp: UInt64) -> CMTime? {
        clock.audioPresentationTimeStamp(timestamp: timestamp, now: currentPresentationTimeStamp().seconds)
            .map { CMTime(seconds: $0) }
    }
}

extension AccsoonSeeMoDevice: AccsoonSeeMoConnectionDelegate {
    func accsoonSeeMoConnectionData(connection: AccsoonSeeMoConnection, data: Data) {
        accsoonSeeMoQueue.sync {
            guard connection === self.connection else {
                return
            }
            let count = data.count
            bitrateStats.mutate { $0.add(bytesTransferred: count) }
            seeMoProtocol.handleData(data: data, now: .now)
        }
    }

    func accsoonSeeMoConnectionClosed(connection: AccsoonSeeMoConnection) {
        accsoonSeeMoQueue.async {
            guard connection === self.connection else {
                return
            }
            logger.info("accsoon-seemo: Connection closed")
            self.periodicTimer.stop()
            self.connection = nil
            self.setStreaming(value: false)
            self.openConnectionSoon()
        }
    }
}

extension AccsoonSeeMoDevice: AccsoonSeeMoProtocolDelegate {
    func accsoonSeeMoProtocolSend(data: Data) {
        connection?.send(data: data)
    }

    func accsoonSeeMoProtocolVideo(frame: AccsoonSeeMoVideoFrame) {
        latestVideoTime = .now
        guard !frame.isConfiguration else {
            videoDecoder?.handleConfiguration(frame: frame)
            return
        }
        let presentationTimeStamp = makeVideoPresentationTimeStamp(timestamp: frame.timestamp)
        guard let videoDecoder,
              videoDecoder.handleFrame(frame: frame, presentationTimeStamp: presentationTimeStamp)
        else {
            return
        }
        setStreaming(value: true)
    }

    func accsoonSeeMoProtocolAudio(frame: AccsoonSeeMoAudioFrame) {
        guard streaming,
              let presentationTimeStamp = makeAudioPresentationTimeStamp(timestamp: frame.timestamp),
              let sampleBuffer = audioDecoder.decode(frame: frame,
                                                     presentationTimeStamp: presentationTimeStamp)
        else {
            return
        }
        delegate?.accsoonSeeMoDeviceOnAudioBuffer(device: self, sampleBuffer)
    }
}

extension AccsoonSeeMoDevice: AccsoonSeeMoVideoDecoderDelegate {
    func accsoonSeeMoVideoDecoderOutput(sampleBuffer: CMSampleBuffer) {
        guard streaming else {
            return
        }
        delegate?.accsoonSeeMoDeviceOnVideoBuffer(device: self, sampleBuffer)
    }
}
