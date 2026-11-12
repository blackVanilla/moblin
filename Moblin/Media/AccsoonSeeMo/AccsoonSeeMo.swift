import AVFoundation
import CoreMedia
@preconcurrency import ExternalAccessory

let accsoonSeeMoQueue = DispatchQueue(label: "com.eerimoq.moblin.accsoon-seemo")
private let accessoryProtocol = "com.accsoon.rtmsu"

protocol AccsoonSeeMoDelegate: AnyObject {
    func accsoonSeeMoAttached(serialNumber: String)
    func accsoonSeeMoConnected(cameraId: UUID)
    func accsoonSeeMoDisconnected(cameraId: UUID)
    func accsoonSeeMoOnVideoBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer)
    func accsoonSeeMoOnAudioBuffer(cameraId: UUID, _ sampleBuffer: CMSampleBuffer)
}

private protocol AccessoryConnectionDelegate: AnyObject {
    func accessoryConnectionData(data: Data)
    func accessoryConnectionClosed(connection: AccessoryConnection)
}

private class AccessoryConnection: NSObject, StreamDelegate, @unchecked Sendable {
    private let session: EASession
    private let inputStream: InputStream
    private let outputStream: OutputStream
    private var runLoop: RunLoop?
    private var running = true
    private var outgoing = Data()
    private var readBuffer = [UInt8](repeating: 0, count: 256 * 1024)
    weak var delegate: (any AccessoryConnectionDelegate)?

    init?(accessory: EAAccessory) {
        guard let session = EASession(accessory: accessory, forProtocol: accessoryProtocol),
              let inputStream = session.inputStream,
              let outputStream = session.outputStream
        else {
            return nil
        }
        self.session = session
        self.inputStream = inputStream
        self.outputStream = outputStream
    }

    func start() {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            self.run(ready: ready)
        }
        thread.name = "accsoon-seemo"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop(delay: Double) {
        perform {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                self.close()
            }
        }
    }

    func send(data: Data) {
        perform {
            self.outgoing += data
            self.flush()
        }
    }

    private func perform(block: @escaping @Sendable () -> Void) {
        guard let runLoop else {
            return
        }
        runLoop.perform(block)
        CFRunLoopWakeUp(runLoop.getCFRunLoop())
    }

    private func run(ready: DispatchSemaphore) {
        let runLoop = RunLoop.current
        self.runLoop = runLoop
        for stream in [inputStream, outputStream] {
            stream.delegate = self
            stream.schedule(in: runLoop, forMode: .default)
            stream.open()
        }
        ready.signal()
        while running {
            runLoop.run(mode: .default, before: .distantFuture)
        }
    }

    private func close() {
        guard running else {
            return
        }
        running = false
        for stream in [inputStream, outputStream] {
            stream.delegate = nil
            stream.close()
            stream.remove(from: .current, forMode: .default)
        }
        delegate?.accessoryConnectionClosed(connection: self)
    }

    private func flush() {
        while !outgoing.isEmpty, outputStream.hasSpaceAvailable {
            let written = outgoing.withUnsafeBytes { pointer in
                outputStream.write(pointer.bindMemory(to: UInt8.self).baseAddress!, maxLength: pointer.count)
            }
            guard written > 0 else {
                break
            }
            outgoing = outgoing.subdata(in: written ..< outgoing.count)
        }
    }

    private func read() {
        var rounds = 0
        while inputStream.hasBytesAvailable, rounds < 32 {
            let count = inputStream.read(&readBuffer, maxLength: readBuffer.count)
            guard count > 0 else {
                break
            }
            delegate?.accessoryConnectionData(data: Data(bytes: readBuffer, count: count))
            rounds += 1
        }
    }

    func stream(_ stream: Stream, handle eventCode: Stream.Event) {
        guard running else {
            return
        }
        switch eventCode {
        case .hasBytesAvailable:
            if stream === inputStream {
                read()
            }
        case .hasSpaceAvailable:
            flush()
        case .endEncountered, .errorOccurred:
            close()
        default:
            break
        }
    }
}

private class AccsoonSeeMoDevice: @unchecked Sendable {
    private let accessory: EAAccessory
    private let cameraId: UUID
    private let latency: Double
    private let softwareDecoding: Bool
    private let colorRange: SettingsStreamColorRange
    private weak var delegate: (any AccsoonSeeMoDelegate)?
    private var started = false
    private let retryTimer = SimpleTimer(queue: accsoonSeeMoQueue)
    private var connection: AccessoryConnection?
    private var seeMoProtocol = AccsoonSeeMoProtocol()
    private let periodicTimer = SimpleTimer(queue: accsoonSeeMoQueue)
    private var bitrateStats = BitrateStats()
    private var streaming = false
    private var latestVideoTime: ContinuousClock.Instant?
    private var videoDecoder: VideoDecoder?
    private var videoFormatDescription: CMFormatDescription?
    private var latestVideoSequence: UInt32?
    private var videoConfigurationSequence: UInt32?
    private var waitingForKeyFrame = true
    private var firstTimestamp: UInt64?
    private var basePresentationTimeStamp: Double = 0
    private var adtsHeader: AdtsHeader?
    private var audioBuffer: AVAudioCompressedBuffer?
    private var pcmAudioBuffer: AVAudioPCMBuffer?
    private var audioDecoder: AVAudioConverter?

    init(accessory: EAAccessory,
         cameraId: UUID,
         latency: Double,
         softwareDecoding: Bool,
         colorRange: SettingsStreamColorRange,
         delegate: (any AccsoonSeeMoDelegate)?)
    {
        self.accessory = accessory
        self.cameraId = cameraId
        self.latency = latency
        self.softwareDecoding = softwareDecoding
        self.colorRange = colorRange
        self.delegate = delegate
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
        accsoonSeeMoQueue.sync {
            bitrateStats.update()
        }
    }

    private func openConnection() {
        guard started, connection == nil else {
            return
        }
        guard let connection = AccessoryConnection(accessory: accessory) else {
            openConnectionSoon()
            return
        }
        logger.info("""
        accsoon-seemo: Connecting to \(accessory.name) \(accessory.serialNumber) \
        \(accessory.firmwareRevision)
        """)
        self.connection = connection
        connection.delegate = self
        connection.start()
        seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = self
        periodicTimer.startPeriodic(interval: 0.1) { [weak self] in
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
        let now = ContinuousClock.now
        seeMoProtocol.periodic(now: now)
        if streaming, let latestVideoTime, latestVideoTime.duration(to: now) > .seconds(2) {
            logger.info("accsoon-seemo: No video")
            setStreaming(value: false)
        }
    }

    private func setStreaming(value: Bool) {
        guard value != streaming else {
            return
        }
        streaming = value
        if streaming {
            delegate?.accsoonSeeMoConnected(cameraId: cameraId)
        } else {
            videoDecoder?.stopRunning()
            videoDecoder = nil
            videoFormatDescription = nil
            latestVideoSequence = nil
            videoConfigurationSequence = nil
            waitingForKeyFrame = true
            firstTimestamp = nil
            adtsHeader = nil
            audioDecoder = nil
            delegate?.accsoonSeeMoDisconnected(cameraId: cameraId)
        }
    }

    private func makePresentationTimeStamp(timestamp: UInt64) -> CMTime? {
        if firstTimestamp == nil {
            firstTimestamp = timestamp
            basePresentationTimeStamp = currentPresentationTimeStamp().seconds + latency
        }
        guard let firstTimestamp, timestamp >= firstTimestamp else {
            return nil
        }
        return CMTime(seconds: basePresentationTimeStamp + Double(timestamp - firstTimestamp) / 1_000_000)
    }

    private func handleVideoConfiguration(frame: AccsoonSeeMoVideoFrame) {
        videoConfigurationSequence = frame.sequence
        let nalUnits = getNalUnits(data: frame.data)
        let formatDescription = readH264NalUnits(data: frame.data, nalUnits: nalUnits, filter: [.sps, .pps])
            .makeFormatDescription()
            ?? readH265NalUnits(data: frame.data, nalUnits: nalUnits, filter: [.vps, .sps, .pps])
            .makeFormatDescription()
        guard let formatDescription, formatDescription != videoFormatDescription else {
            return
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        logger.info("accsoon-seemo: Video is \(dimensions.width)x\(dimensions.height)")
        videoFormatDescription = formatDescription
        videoDecoder?.stopRunning()
        videoDecoder = VideoDecoder(name: "accsoon-seemo",
                                    lockQueue: accsoonSeeMoQueue,
                                    softwareDecoding: softwareDecoding,
                                    colorRange: colorRange)
        videoDecoder?.delegate = self
        videoDecoder?.startRunning(formatDescription: formatDescription)
        waitingForKeyFrame = true
    }

    private func handleVideoFrame(frame: AccsoonSeeMoVideoFrame) {
        let isKeyFrame = frame.sequence == videoConfigurationSequence
        if let latestVideoSequence, frame.sequence != latestVideoSequence &+ 1 {
            waitingForKeyFrame = true
        }
        latestVideoSequence = frame.sequence
        if waitingForKeyFrame {
            guard isKeyFrame else {
                return
            }
            waitingForKeyFrame = false
        }
        guard let videoDecoder,
              let videoFormatDescription,
              let presentationTimeStamp = makePresentationTimeStamp(timestamp: frame.timestamp)
        else {
            return
        }
        var data = frame.data
        removeNalUnitStartCodes(&data, getNalUnits(data: data))
        let blockBuffer = data.makeBlockBuffer()
        var sampleSize = blockBuffer?.dataLength ?? 0
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: presentationTimeStamp,
                                        decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault,
                                   dataBuffer: blockBuffer,
                                   dataReady: true,
                                   makeDataReadyCallback: nil,
                                   refcon: nil,
                                   formatDescription: videoFormatDescription,
                                   sampleCount: 1,
                                   sampleTimingEntryCount: 1,
                                   sampleTimingArray: &timing,
                                   sampleSizeEntryCount: 1,
                                   sampleSizeArray: &sampleSize,
                                   sampleBufferOut: &sampleBuffer) == noErr,
            let sampleBuffer
        else {
            return
        }
        sampleBuffer.setIsSync(isKeyFrame)
        videoDecoder.decodeSampleBuffer(sampleBuffer)
        setStreaming(value: true)
    }

    private func setupAudioDecoder(header: AdtsHeader) {
        adtsHeader = header
        audioDecoder = nil
        guard let formatDescription = header.makeFormatDescription(),
              let streamBasicDescription =
              CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
              let audioFormat = AVAudioFormat(streamDescription: streamBasicDescription),
              let pcmAudioFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                                 sampleRate: audioFormat.sampleRate,
                                                 channels: audioFormat.channelCount,
                                                 interleaved: audioFormat.isInterleaved)
        else {
            logger.info("accsoon-seemo: Failed to create audio format")
            return
        }
        logger.info("accsoon-seemo: Audio in: \(audioFormat), out: \(pcmAudioFormat)")
        audioBuffer = AVAudioCompressedBuffer(format: audioFormat,
                                              packetCapacity: 1,
                                              maximumPacketSize: 1024 * Int(audioFormat.channelCount))
        pcmAudioBuffer = AVAudioPCMBuffer(pcmFormat: pcmAudioFormat,
                                          frameCapacity: streamBasicDescription.pointee.mFramesPerPacket)
        audioDecoder = AVAudioConverter(from: audioFormat, to: pcmAudioFormat)
    }

    private func handleAudioFrame(frame: AccsoonSeeMoAudioFrame) {
        guard streaming, let header = AdtsHeader(data: frame.data) else {
            return
        }
        if !header.isSameFormatDescription(other: adtsHeader) {
            setupAudioDecoder(header: header)
        }
        let headerSize = header.protectionAbsent ? AdtsHeader.size : AdtsHeader.size + 2
        let length = frame.data.count - headerSize
        guard let audioDecoder, let audioBuffer, let pcmAudioBuffer,
              length > 0, length <= audioBuffer.maximumPacketSize,
              let presentationTimeStamp = makePresentationTimeStamp(timestamp: frame.timestamp)
        else {
            return
        }
        audioBuffer.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0,
                                                                               mVariableFramesInPacket: 0,
                                                                               mDataByteSize: UInt32(length))
        audioBuffer.packetCount = 1
        audioBuffer.byteLength = UInt32(length)
        frame.data.withUnsafeBytes { pointer in
            audioBuffer.data.copyMemory(from: pointer.baseAddress! + headerSize, byteCount: length)
        }
        var error: NSError?
        audioDecoder.convert(to: pcmAudioBuffer, error: &error) { _, inputStatus in
            inputStatus.pointee = .haveData
            return audioBuffer
        }
        guard error == nil, let sampleBuffer = pcmAudioBuffer.makeSampleBuffer(presentationTimeStamp) else {
            return
        }
        delegate?.accsoonSeeMoOnAudioBuffer(cameraId: cameraId, sampleBuffer)
    }
}

extension AccsoonSeeMoDevice: AccessoryConnectionDelegate {
    fileprivate func accessoryConnectionData(data: Data) {
        accsoonSeeMoQueue.async {
            self.bitrateStats.add(bytesTransferred: data.count)
            self.seeMoProtocol.handleData(data: data, now: .now)
        }
    }

    fileprivate func accessoryConnectionClosed(connection: AccessoryConnection) {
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
        if frame.isConfiguration {
            handleVideoConfiguration(frame: frame)
        } else {
            handleVideoFrame(frame: frame)
        }
    }

    func accsoonSeeMoProtocolAudio(frame: AccsoonSeeMoAudioFrame) {
        handleAudioFrame(frame: frame)
    }
}

extension AccsoonSeeMoDevice: VideoDecoderDelegate {
    func videoDecoderOutputSampleBuffer(_: VideoDecoder, _ sampleBuffer: CMSampleBuffer) {
        delegate?.accsoonSeeMoOnVideoBuffer(cameraId: cameraId, sampleBuffer)
    }
}

class AccsoonSeeMo: @unchecked Sendable {
    private let softwareDecoding: Bool
    private let colorRange: SettingsStreamColorRange
    private weak var delegate: (any AccsoonSeeMoDelegate)?
    private var observers: [any NSObjectProtocol] = []
    private var accessories: [String: EAAccessory] = [:]
    private var devices: [String: AccsoonSeeMoDevice] = [:]

    init(softwareDecoding: Bool, colorRange: SettingsStreamColorRange, delegate: any AccsoonSeeMoDelegate) {
        self.softwareDecoding = softwareDecoding
        self.colorRange = colorRange
        self.delegate = delegate
    }

    func start() {
        logger.debug("accsoon-seemo: Start")
        EAAccessoryManager.shared().registerForLocalNotifications()
        let center = NotificationCenter.default
        for name in [Notification.Name.EAAccessoryDidConnect, .EAAccessoryDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateAccessories()
            })
        }
        updateAccessories()
    }

    func stop() {
        logger.debug("accsoon-seemo: Stop")
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        EAAccessoryManager.shared().unregisterForLocalNotifications()
        for device in devices.values {
            device.stop()
        }
        devices.removeAll()
        accessories.removeAll()
    }

    func startDevice(serialNumber: String, cameraId: UUID, latency: Double) {
        guard let accessory = accessories[serialNumber], devices[serialNumber] == nil else {
            return
        }
        let device = AccsoonSeeMoDevice(accessory: accessory,
                                        cameraId: cameraId,
                                        latency: latency,
                                        softwareDecoding: softwareDecoding,
                                        colorRange: colorRange,
                                        delegate: delegate)
        devices[serialNumber] = device
        device.start()
    }

    func isAnyDeviceAttached() -> Bool {
        !accessories.isEmpty
    }

    func updateStats() -> [BitrateStatsInstant] {
        devices.values.map { $0.updateStats() }
    }

    private func updateAccessories() {
        var attachedAccessories: [String: EAAccessory] = [:]
        for accessory in EAAccessoryManager.shared().connectedAccessories
            where accessory.protocolStrings.contains(accessoryProtocol)
        {
            attachedAccessories[accsoonSeeMoSerialNumber(accessory: accessory)] = accessory
        }
        for (serialNumber, accessory) in accessories
            where attachedAccessories[serialNumber]?.connectionID != accessory.connectionID
        {
            accessories.removeValue(forKey: serialNumber)
            devices.removeValue(forKey: serialNumber)?.stop()
        }
        for (serialNumber, accessory) in attachedAccessories where accessories[serialNumber] == nil {
            accessories[serialNumber] = accessory
            delegate?.accsoonSeeMoAttached(serialNumber: serialNumber)
        }
    }
}

private func accsoonSeeMoSerialNumber(accessory: EAAccessory) -> String {
    if accessory.serialNumber.isEmpty {
        String(accessory.connectionID)
    } else {
        accessory.serialNumber
    }
}
