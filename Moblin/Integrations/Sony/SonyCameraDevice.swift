import CoreBluetooth
import Foundation

private let connectTimeout = 30.0
private let pairingTimeout = 30.0
private let startStreamingTimeout = 45.0
private let batteryPollInterval = 30.0
private let maximumRejectedAttempts = 5
private let maximumReconnectAttempts = 5
private let silentStreamingModeAttempts = 20

private struct SonyCameraRejectedError: Error, CustomStringConvertible {
    let type: SonyCameraTunnelSetType
    let response: Data
    var description: String {
        "Sony camera rejected \(type) with \(response.hexString())"
    }
}

enum SonyCameraDeviceState: Equatable {
    case idle
    case connecting
    case pairing
    case pairingFailed
    case configuring
    case waitingForWifiOff
    case waitingForWifiOn
    case refusingToStream(SonyCameraRefusalReason)
    case startingStream
    case streaming
    case stoppingStream
    case failed

    func isBusy() -> Bool {
        switch self {
        case .idle, .pairingFailed, .failed:
            false
        default:
            true
        }
    }
}

struct SonyCameraStreamSettings: Equatable {
    var resolution: SettingsSonyCameraResolution = .r1080p
    var fps: SettingsSonyCameraFps = .low
    var bitrate: UInt32 = 6_000_000
    var destination = SonyCameraDestination(url: "", streamKey: "")
    var writtenStreamKey: String?
    var rewriteDestination = false
    var turnOffStreamingMode = true
}

@MainActor
protocol SonyCameraDeviceDelegate: AnyObject {
    func sonyCameraDeviceState(_ device: SonyCameraDevice, state: SonyCameraDeviceState)
    func sonyCameraDeviceUrl(_ device: SonyCameraDevice, url: String)
    func sonyCameraDeviceStreamKeyWritten(_ device: SonyCameraDevice, streamKey: String)
    func sonyCameraDeviceBattery(_ device: SonyCameraDevice, percentage: Int)
    func sonyCameraDeviceNetwork(_ device: SonyCameraDevice, network: SonyCameraNetwork)
    func sonyCameraDeviceSettingsRejected(_ device: SonyCameraDevice)
}

@MainActor
final class SonyCameraDevice {
    private enum Event {
        case streaming(Bool)
        case streamFailed
        case battery
        case stop
        case disconnected
        case timeout
    }

    weak var delegate: (any SonyCameraDeviceDelegate)?
    private var state: SonyCameraDeviceState = .idle
    private let createConnection: @MainActor () -> any SonyCameraConnection
    private let pollInterval: Double
    private var connection: any SonyCameraConnection
    private var task: Task<Void, Never>?
    private var sessionId: UInt8 = 0
    private var getResponseId = sonyCameraTunnelGetResponseId
    private var currentRunId: UUID?
    private var streamingModeEnabled = false
    private var isStreamingModeOn = false
    private var isWifiSettable = false
    private var turnOffStreamingMode = true
    private var isStreaming = false
    private var waitCount = 0
    private var events: AsyncStream<Event>.Continuation?
    private let startTimer = MainTimer()
    private let batteryTimer = MainTimer()
    private var rejectedSettings: SonyCameraStreamSettings?

    init(
        createConnection: @escaping @MainActor () -> any SonyCameraConnection = { SonyCameraBleConnection() },
        pollInterval: Double = 1.0
    ) {
        self.createConnection = createConnection
        self.pollInterval = pollInterval
        connection = createConnection()
    }

    func startLiveStream(deviceId: UUID, settings: SonyCameraStreamSettings) {
        turnOffStreamingMode = settings.turnOffStreamingMode
        start(deviceId: deviceId, settings: settings)
    }

    func readUrl(deviceId: UUID) {
        guard !state.isBusy() else {
            return
        }
        start(deviceId: deviceId, settings: nil)
    }

    func stopLiveStream(turnOffStreamingMode: Bool) {
        self.turnOffStreamingMode = turnOffStreamingMode
        guard state.isBusy() else {
            setState(.idle)
            return
        }
        currentRunId = nil
        setState(.stoppingStream)
        interrupt()
    }

    private func start(deviceId: UUID, settings: SonyCameraStreamSettings?) {
        let previousTask = task
        let runId = UUID()
        currentRunId = runId
        interrupt()
        setState(.connecting)
        task = Task { [weak self] in
            await previousTask?.value
            await self?.run(runId: runId, deviceId: deviceId, settings: settings)
        }
    }

    private func interrupt() {
        events?.yield(.stop)
        if !streamingModeEnabled {
            connection.disconnect()
        }
    }

    private func setState(_ state: SonyCameraDeviceState) {
        guard self.state != state else {
            return
        }
        logger.info("sony-camera: State \(self.state) -> \(state)")
        self.state = state
        delegate?.sonyCameraDeviceState(self, state: state)
    }

    private func run(runId: UUID, deviceId: UUID, settings: SonyCameraStreamSettings?) async {
        var finalState = SonyCameraDeviceState.idle
        do {
            try checkIsCurrent(runId)
            try await connect(runId: runId, deviceId: deviceId)
            let url = try await readCameraUrl()
            if let settings {
                if !isStreaming {
                    try await writeSettings(
                        runId: runId,
                        deviceId: deviceId,
                        url: url,
                        settings: settings
                    )
                    try await waitForWifiOn(runId: runId, deviceId: deviceId)
                }
                try await stream(runId: runId, settings: settings)
            }
        } catch {
            if currentRunId == runId {
                logger.info("sony-camera: Failed with error \(error)")
                finalState = state == .pairing ? .pairingFailed : .failed
            }
        }
        await disableStreaming()
        startTimer.stop()
        batteryTimer.stop()
        events = nil
        connection.disconnect()
        if currentRunId == nil || currentRunId == runId {
            setState(finalState)
        }
    }

    private func connect(runId: UUID, deviceId: UUID) async throws {
        setState(.connecting)
        waitCount = 0
        try await connectAndReadSession(runId: runId, deviceId: deviceId)
        try await connection.subscribe(sonyCameraTunnelSetResponseId)
        try await connection.subscribe(sonyCameraTunnelNotificationId)
        try await connection.subscribe(sonyCameraStatusId)
        let response = try await send(.open, sonyCameraTunnelOpenType, sonyCameraTunnelClientName)
        guard response.count == 3, response[1] == 0xBB else {
            throw "Unexpected Sony camera open response \(response.hexString())"
        }
        getResponseId = CBUUID(data: Data(response.suffix(2)))
        isWifiSettable = try await isSonyCameraWifiSettable(
            functions: get(type: SonyCameraTunnelGetType.functions.rawValue, body: Data([0xFF, 0xFF]))
        )
        try await handleStatus(SonyCameraStatus(data: connection.read(sonyCameraStatusId)))
        try await connection.subscribe(sonyCameraNetworkId)
        try await readNetwork()
        try await readBattery()
    }

    private func connectAndReadSession(runId: UUID, deviceId: UUID) async throws {
        do {
            try await openConnection(deviceId: deviceId)
            try await readSession()
        } catch {
            guard currentRunId == runId, connection.isConnected() else {
                throw error
            }
            logger.info("sony-camera: Pairing as session is not available: \(error)")
            setState(.pairing)
            try await pair()
            connection.disconnect()
            try checkIsCurrent(runId)
            try await openConnection(deviceId: deviceId)
            try await readSession()
            setState(.connecting)
        }
    }

    private func openConnection(deviceId: UUID) async throws {
        connection = createConnection()
        connection.onNotification = { [weak self] id, data in
            self?.handleNotification(id: id, data: data)
        }
        connection.onDisconnected = { [weak self] in
            self?.events?.yield(.disconnected)
        }
        try await connection.connect(deviceId: deviceId, timeout: connectTimeout)
    }

    private func readSession() async throws {
        let session = try await connection.read(sonyCameraTunnelSessionId, timeout: pairingTimeout)
        guard session.count == 2, session[0] == 1, session[1] != 0 else {
            throw "Unexpected Sony camera session \(session.hexString())"
        }
        sessionId = session[1]
    }

    private func pair() async throws {
        try await connection.subscribe(sonyCameraPairingResultId, timeout: pairingTimeout)
        try await connection.write(sonyCameraPairingCommandId, sonyCameraPairingCommand)
        while true {
            let data = try await connection.nextNotification(
                sonyCameraPairingResultId,
                timeout: pairingTimeout
            )
            guard let ok = parseSonyCameraPairingResult(data: data) else {
                continue
            }
            guard ok else {
                throw "Sony camera pairing failed"
            }
            return
        }
    }

    private func readCameraUrl() async throws -> String {
        let url = try await String(bytes: get(.url), encoding: .utf8) ?? ""
        delegate?.sonyCameraDeviceUrl(self, url: url)
        return url
    }

    private func isDestinationWritten(url: String, settings: SonyCameraStreamSettings) async throws -> Bool {
        let destination = settings.destination
        logger.info("""
        sony-camera: Destination is \(url == destination.url ? "same" : "different"), stream key is \
        \(settings.writtenStreamKey.map { $0 == destination.streamKey ? "same" : "different" } ?? "unknown")
        """)
        guard !settings.rewriteDestination, url == destination.url,
              settings.writtenStreamKey ?? destination.streamKey == destination.streamKey
        else {
            return false
        }
        if let port = destination.port, try await parseSonyCameraPort(body: get(.port)) != port {
            return false
        }
        if let latency = destination.latency {
            let cameraLatency = try await SonyCameraLatency(body: get(.latency))
            return cameraLatency.current == cameraLatency.closest(latency: latency)
        }
        return true
    }

    private func writeSettings(
        runId: UUID,
        deviceId: UUID,
        url: String,
        settings: SonyCameraStreamSettings
    ) async throws {
        if try await !isDestinationWritten(url: url, settings: settings) {
            try await turnOffStreamingModeIfNeeded()
            try await writeWhenAllowed(runId: runId, deviceId: deviceId) {
                try await self.set(.openDestination, Data())
                try await self.writeDestination(settings.destination)
            }
            connection.disconnect()
            try checkIsCurrent(runId)
            try await connect(runId: runId, deviceId: deviceId)
        }
        if try await !isConfigured(settings: settings), !isRejected(settings: settings) {
            try await turnOffStreamingModeIfNeeded()
            do {
                try await writeWhenAllowed(runId: runId, deviceId: deviceId) {
                    try await self.configure(settings: settings)
                }
            } catch let error as SonyCameraRejectedError {
                logger.info("sony-camera: Using stream settings in the camera: \(error)")
                rejectedSettings = settings
                delegate?.sonyCameraDeviceSettingsRejected(self)
            }
        }
    }

    private func isRejected(settings: SonyCameraStreamSettings) -> Bool {
        rejectedSettings?.resolution == settings.resolution
            && rejectedSettings?.fps == settings.fps
            && rejectedSettings?.bitrate == settings.bitrate
    }

    private func turnOffStreamingModeIfNeeded() async throws {
        setState(.configuring)
        if isStreamingModeOn {
            try await set(.streamingMode, Data([sonyCameraOff]))
        }
    }

    private func writeWhenAllowed(
        runId: UUID,
        deviceId: UUID,
        write: () async throws -> Void
    ) async throws {
        var attempt = 0
        while true {
            do {
                try await write()
                setState(.configuring)
                return
            } catch let error as SonyCameraRejectedError {
                if try await isWifiOn() {
                    if state != .waitingForWifiOff {
                        logger.info("sony-camera: \(error)")
                        try await setWifi(isOn: false)
                        setState(.waitingForWifiOff)
                    }
                } else {
                    attempt += 1
                    if attempt == maximumRejectedAttempts {
                        throw error
                    }
                }
                try await stayAwakeAndSleep(runId: runId)
            } catch {
                try await reconnect(runId: runId, deviceId: deviceId, error: error)
            }
        }
    }

    private func writeDestination(_ destination: SonyCameraDestination) async throws {
        try await set(.url, Data(destination.url.utf8))
        if let port = destination.port {
            try await set(.port, packSonyCameraPort(port))
        }
        if let latency = destination.latency {
            let closest = try await SonyCameraLatency(body: get(.latency)).closest(latency: latency)
            try await set(.latency, packSonyCameraLatency(closest))
            let current = try await SonyCameraLatency(body: get(.latency)).current
            logger.info("sony-camera: SRT latency \(closest) ms written, camera has \(current) ms")
        }
        try await set(.streamKey, Data(destination.streamKey.utf8))
        guard try await readCameraUrl() == destination.url else {
            throw "Sony camera did not store the destination"
        }
        delegate?.sonyCameraDeviceStreamKeyWritten(self, streamKey: destination.streamKey)
    }

    private func waitForWifiOn(runId: UUID, deviceId: UUID) async throws {
        while true {
            do {
                if try await isWifiOn() {
                    return
                }
                if state != .waitingForWifiOn {
                    try await setWifi(isOn: true)
                    setState(.waitingForWifiOn)
                }
                try await stayAwakeAndSleep(runId: runId)
            } catch {
                try await reconnect(runId: runId, deviceId: deviceId, error: error)
            }
        }
    }

    private func reconnect(runId: UUID, deviceId: UUID, error: any Error) async throws {
        guard currentRunId == runId, !connection.isConnected() else {
            throw error
        }
        logger.info("sony-camera: Reconnecting as the camera disconnected: \(error)")
        for attempt in 1 ... maximumReconnectAttempts {
            try await sleep(runId: runId)
            do {
                try await connect(runId: runId, deviceId: deviceId)
                return
            } catch {
                try checkIsCurrent(runId)
                connection.disconnect()
                if attempt == maximumReconnectAttempts {
                    throw error
                }
            }
        }
    }

    @discardableResult
    private func readNetwork() async throws -> SonyCameraNetwork? {
        guard let network = try await SonyCameraNetwork(data: connection.read(sonyCameraNetworkId)) else {
            return nil
        }
        delegate?.sonyCameraDeviceNetwork(self, network: network)
        return network
    }

    private func setWifi(isOn: Bool) async throws {
        guard isWifiSettable else {
            return
        }
        isWifiSettable = false
        do {
            try await set(.wifi, Data([isOn ? sonyCameraOn : sonyCameraOff]))
            logger.info("sony-camera: Turned \(isOn ? "on" : "off") WiFi")
        } catch let error as SonyCameraRejectedError {
            logger.info("sony-camera: \(error)")
        }
    }

    private func isWifiOn() async throws -> Bool {
        try await readNetwork()?.isOn ?? true
    }

    private func stayAwakeAndSleep(runId: UUID) async throws {
        if waitCount.isMultiple(of: 20) {
            try? await connection.write(sonyCameraControlId, sonyCameraStayAwakeCommand)
        }
        waitCount += 1
        try await sleep(runId: runId)
    }

    private func sleep(runId: UUID) async throws {
        try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        try checkIsCurrent(runId)
    }

    private func readBattery() async throws {
        if let percentage = try await parseSonyCameraBatteryPercentage(
            data: connection.read(sonyCameraBatteryId)
        ) {
            delegate?.sonyCameraDeviceBattery(self, percentage: percentage)
        }
    }

    private func stream(runId: UUID, settings _: SonyCameraStreamSettings) async throws {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        events = continuation
        if isStreaming {
            streamingModeEnabled = true
        } else {
            setState(.startingStream)
            streamingModeEnabled = true
            try await enableStreamingMode(runId: runId)
            try checkIsCurrent(runId)
            setState(.startingStream)
            if !isStreaming {
                try await set(.streaming, Data([sonyCameraOn]))
            }
        }
        startTimer.startSingleShot(timeout: startStreamingTimeout) { [weak self] in
            self?.events?.yield(.timeout)
        }
        try checkIsCurrent(runId)
        if isStreaming {
            handleStreaming()
        }
        for await event in stream {
            switch event {
            case .streaming(true):
                handleStreaming()
            case .streaming(false):
                if state == .streaming {
                    throw "Sony camera stopped streaming"
                }
            case .streamFailed:
                guard state == .startingStream else {
                    throw "Sony camera reported a streaming error"
                }
                try await sleep(runId: runId)
                try await sleep(runId: runId)
                try await enableStreamingMode(runId: runId)
                setState(.startingStream)
                try await set(.streaming, Data([sonyCameraOn]))
            case .battery:
                try? await readBattery()
            case .stop:
                return
            case .disconnected:
                streamingModeEnabled = false
                throw "Sony camera disconnected"
            case .timeout:
                throw "Sony camera did not start streaming"
            }
        }
    }

    private func enableStreamingMode(runId: UUID) async throws {
        var attempt = 1
        while !isStreamingModeOn {
            do {
                try await set(.streamingMode, Data([sonyCameraOn]))
                return
            } catch let error as SonyCameraRejectedError {
                guard try await isWifiOn() else {
                    throw error
                }
                let reason = SonyCameraRefusalReason(response: error.response)
                if attempt == 2 {
                    await logDiagnostics()
                    if try await isStartedWithoutStreamingMode() {
                        return
                    }
                }
                if attempt >= silentStreamingModeAttempts, state != .refusingToStream(reason) {
                    logger.info("sony-camera: Streaming mode not enabled: \(error)")
                    setState(.refusingToStream(reason))
                }
            }
            attempt += 1
            try await stayAwakeAndSleep(runId: runId)
        }
    }

    private func isStartedWithoutStreamingMode() async throws -> Bool {
        let response = try await send(
            .set,
            SonyCameraTunnelSetType.streaming.rawValue,
            Data([sonyCameraOn])
        )
        logger.info("sony-camera: Start without streaming mode gave \(response.hexString())")
        return response.first == 0
    }

    private func logDiagnostics() async {
        for (name, id) in [
            ("status", sonyCameraStatusId),
            ("media", sonyCameraMediaId),
            ("battery", sonyCameraBatteryId),
        ] {
            let value = await (try? connection.read(id).hexString()) ?? "error"
            logger.info("sony-camera: Diagnostics \(name) \(value)")
        }
        for (type, body) in [
            (2, [0xFF, 0xFF]), (2, [0, 1]), (2, [0, 2]), (2, [0, 3]), (2, [0, 4]),
            (3, []), (3, [0xFF, 0xFF]), (3, [0, 1]), (3, [0, 2]),
            (4, []), (5, []), (6, []), (8, []), (9, []), (10, []), (11, []), (12, []), (13, []),
            (17, []), (19, []), (20, []), (21, []),
        ] as [(UInt32, [UInt8])] {
            guard connection.isConnected() else {
                return
            }
            let value: String
            do {
                value = try await get(type: type, body: Data(body)).hexString()
            } catch {
                value = "error \((error as NSError).code)"
            }
            logger.info("sony-camera: Diagnostics get \(type) \(Data(body).hexString()) \(value)")
        }
    }

    private func handleStreaming() {
        startTimer.stop()
        setState(.streaming)
        batteryTimer.startPeriodic(interval: batteryPollInterval) { [weak self] in
            self?.events?.yield(.battery)
        }
    }

    private func isConfigured(settings: SonyCameraStreamSettings) async throws -> Bool {
        let resolution = try await SonyCameraChoice(body: get(.resolution)).current
        let fps = try await SonyCameraChoice(body: get(.fps))
        let bitrate = try await SonyCameraBitrate(body: get(.bitrate))
        logger.info("""
        sony-camera: Camera has resolution \(resolution), FPS \(fps.current) and bitrate \(bitrate.current)
        """)
        return resolution == settings.resolution.toSonyCamera()
            && fps.current == settings.fps.toSonyCamera(choice: fps)
            && bitrate.current == bitrate.closest(bitrate: settings.bitrate)
    }

    private func configure(settings: SonyCameraStreamSettings) async throws {
        try await set(.imageQuality, Data([sonyCameraCustomImageQuality]))
        try await set(.resolution, Data([settings.resolution.toSonyCamera()]))
        let fps = try await SonyCameraChoice(body: get(.fps))
        guard let value = settings.fps.toSonyCamera(choice: fps) else {
            throw "Sony camera supports no frame rate at this resolution"
        }
        try await set(.fps, Data([value]))
        let bitrate = try await SonyCameraBitrate(body: get(.bitrate))
        try await set(.bitrate, bitrate.pack(bitrate: settings.bitrate))
    }

    private func disableStreaming() async {
        guard streamingModeEnabled else {
            return
        }
        streamingModeEnabled = false
        var types: [SonyCameraTunnelSetType] = [.streaming]
        if turnOffStreamingMode {
            types.append(.streamingMode)
        }
        for type in types {
            do {
                try await set(type, Data([sonyCameraOff]))
            } catch {
                logger.info("sony-camera: Failed to turn off \(type) with error \(error)")
            }
        }
        isStreaming = false
    }

    private func checkIsCurrent(_ runId: UUID) throws {
        if currentRunId != runId {
            throw CancellationError()
        }
    }

    private func get(_ type: SonyCameraTunnelGetType) async throws -> Data {
        try await get(type: type.rawValue, body: Data())
    }

    private func get(type: UInt32, body: Data) async throws -> Data {
        let request = SonyCameraTunnelFrame(operation: .get, type: type, sessionId: sessionId, body: body)
        try await connection.write(sonyCameraTunnelGetId, request.pack())
        let response = try await SonyCameraTunnelFrame(data: connection.read(getResponseId))
        guard response.operation == .get, response.type == type else {
            throw "Unexpected Sony camera response to get \(type)"
        }
        return response.body
    }

    private func set(_ type: SonyCameraTunnelSetType, _ body: Data) async throws {
        let response = try await send(.set, type.rawValue, body)
        guard response.first == 0 else {
            throw SonyCameraRejectedError(type: type, response: response)
        }
    }

    private func send(
        _ operation: SonyCameraTunnelOperation,
        _ type: UInt32,
        _ body: Data
    ) async throws -> Data {
        connection.clearNotifications(sonyCameraTunnelSetResponseId)
        let request = SonyCameraTunnelFrame(
            operation: operation,
            type: type,
            sessionId: sessionId,
            body: body
        )
        guard body.count <= min(connection.maximumWriteLength(), 255) - 13 else {
            throw "Too long value for Sony camera"
        }
        try await connection.write(sonyCameraTunnelSetId, request.pack())
        while true {
            let data = try await connection.nextNotification(sonyCameraTunnelSetResponseId)
            let response = try SonyCameraTunnelFrame(data: data)
            if response.operation == operation, response.type == type {
                return response.body
            }
        }
    }

    private func handleNotification(id: CBUUID, data: Data) {
        switch id {
        case sonyCameraStatusId:
            handleStatus(SonyCameraStatus(data: data))
        case sonyCameraNetworkId:
            if let network = SonyCameraNetwork(data: data) {
                delegate?.sonyCameraDeviceNetwork(self, network: network)
            }
        case sonyCameraTunnelNotificationId:
            guard let frame = try? SonyCameraTunnelFrame(data: data),
                  frame.type == sonyCameraTunnelStreamErrorType
            else {
                return
            }
            logger.info("sony-camera: Streaming error \(frame.body.hexString())")
            if isSonyCameraStreamErrorFatal(body: frame.body) {
                events?.yield(.streamFailed)
            }
        default:
            break
        }
    }

    private func handleStatus(_ status: SonyCameraStatus) {
        if let streamingMode = status.streamingMode {
            isStreamingModeOn = streamingMode
        }
        guard let streaming = status.streaming, streaming != isStreaming else {
            return
        }
        isStreaming = streaming
        events?.yield(.streaming(streaming))
    }
}
