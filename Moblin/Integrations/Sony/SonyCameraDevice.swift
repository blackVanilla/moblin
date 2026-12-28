import CoreBluetooth
import Foundation

private let connectTimeout = 30.0
private let pairingTimeout = 30.0
private let startStreamingTimeout = 30.0
private let batteryPollInterval = 30.0

enum SonyCameraDeviceState {
    case idle
    case connecting
    case pairing
    case pairingFailed
    case configuring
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
}

@MainActor
protocol SonyCameraDeviceDelegate: AnyObject {
    func sonyCameraDeviceState(_ device: SonyCameraDevice, state: SonyCameraDeviceState)
    func sonyCameraDeviceUrl(_ device: SonyCameraDevice, url: String)
    func sonyCameraDeviceBattery(_ device: SonyCameraDevice, percentage: Int)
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
    private var connection = SonyCameraBleConnection()
    private var task: Task<Void, Never>?
    private var sessionId: UInt8 = 0
    private var getResponseId = sonyCameraTunnelGetResponseId
    private var currentRunId: UUID?
    private var streamingModeEnabled = false
    private var isStreaming = false
    private var events: AsyncStream<Event>.Continuation?
    private let startTimer = MainTimer()
    private let batteryTimer = MainTimer()

    func startLiveStream(deviceId: UUID, settings: SonyCameraStreamSettings) {
        start(deviceId: deviceId, settings: settings)
    }

    func readUrl(deviceId: UUID) {
        guard !state.isBusy() else {
            return
        }
        start(deviceId: deviceId, settings: nil)
    }

    func stopLiveStream() {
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
            try await readCameraUrl()
            if let settings {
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
        try await connectAndReadSession(runId: runId, deviceId: deviceId)
        try await connection.subscribe(sonyCameraTunnelSetResponseId)
        try await connection.subscribe(sonyCameraTunnelNotificationId)
        try await connection.subscribe(sonyCameraStatusId)
        let response = try await send(.open, sonyCameraTunnelOpenType, sonyCameraTunnelClientName)
        guard response.count == 3, response[1] == 0xBB else {
            throw "Unexpected Sony camera open response \(response.hexString())"
        }
        getResponseId = CBUUID(data: Data(response.suffix(2)))
        try await handleStatus(SonyCameraStatus(data: connection.read(sonyCameraStatusId)))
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
        connection = SonyCameraBleConnection()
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

    private func readCameraUrl() async throws {
        let url = try await String(bytes: get(.url), encoding: .utf8) ?? ""
        delegate?.sonyCameraDeviceUrl(self, url: url)
    }

    private func readBattery() async throws {
        if let percentage = try await parseSonyCameraBatteryPercentage(
            data: connection.read(sonyCameraBatteryId)
        ) {
            delegate?.sonyCameraDeviceBattery(self, percentage: percentage)
        }
    }

    private func stream(runId: UUID, settings: SonyCameraStreamSettings) async throws {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        events = continuation
        if isStreaming {
            streamingModeEnabled = true
        } else {
            setState(.configuring)
            try await configure(settings: settings)
            try checkIsCurrent(runId)
            setState(.startingStream)
            streamingModeEnabled = true
            try await set(.streamingMode, Data([sonyCameraOn]))
            try checkIsCurrent(runId)
            try await set(.streaming, Data([sonyCameraOn]))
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
                throw "Sony camera reported a streaming error"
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

    private func handleStreaming() {
        startTimer.stop()
        setState(.streaming)
        batteryTimer.startPeriodic(interval: batteryPollInterval) { [weak self] in
            self?.events?.yield(.battery)
        }
    }

    private func configure(settings: SonyCameraStreamSettings) async throws {
        try await set(.resolution, Data([settings.resolution.toSonyCamera()]))
        let fps = try await SonyCameraChoice(body: get(.fps))
        guard let value = settings.fps.toSonyCamera(choice: fps) else {
            throw "Sony camera supports no frame rate at this resolution"
        }
        try await set(.fps, Data([value]))
        try await set(.imageQuality, Data([sonyCameraCustomImageQuality]))
        let bitrate = try await SonyCameraBitrate(body: get(.bitrate))
        try await set(.bitrate, bitrate.pack(bitrate: settings.bitrate))
    }

    private func disableStreaming() async {
        guard streamingModeEnabled else {
            return
        }
        streamingModeEnabled = false
        for type in [SonyCameraTunnelSetType.streaming, .streamingMode] {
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
        let request = SonyCameraTunnelFrame(operation: .get, type: type.rawValue, sessionId: sessionId)
        try await connection.write(sonyCameraTunnelGetId, request.pack())
        let response = try await SonyCameraTunnelFrame(data: connection.read(getResponseId))
        guard response.operation == .get, response.type == type.rawValue else {
            throw "Unexpected Sony camera response to get \(type)"
        }
        return response.body
    }

    private func set(_ type: SonyCameraTunnelSetType, _ body: Data) async throws {
        let response = try await send(.set, type.rawValue, body)
        guard response.first == 0 else {
            throw "Sony camera rejected \(type) with \(response.hexString())"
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
        case sonyCameraTunnelNotificationId:
            guard let frame = try? SonyCameraTunnelFrame(data: data),
                  frame.type == sonyCameraTunnelStreamErrorType, frame.body.first != 0
            else {
                return
            }
            logger.info("sony-camera: Streaming error \(frame.body.hexString())")
            events?.yield(.streamFailed)
        default:
            break
        }
    }

    private func handleStatus(_ status: SonyCameraStatus) {
        guard let streaming = status.streaming, streaming != isStreaming else {
            return
        }
        isStreaming = streaming
        events?.yield(.streaming(streaming))
    }
}
