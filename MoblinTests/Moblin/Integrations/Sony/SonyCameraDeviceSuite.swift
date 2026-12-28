import CoreBluetooth
import Foundation
@testable import Moblin
import Testing

private let url = "rtmp://10.0.0.2:1935/live"
private nonisolated(unsafe) let getResponseId = CBUUID(string: "BB23")

@MainActor
private final class FakeCamera {
    var url = ""
    var streamKey = ""
    var resolution: UInt8 = 3
    var fps: UInt8 = 4
    var imageQuality: UInt8 = 2
    var bitrate: UInt16 = 60
    var isWifiOn = true
    var isWifiSettable = false
    var streamingModeRefusalCode: UInt8?
    var isRejectingSettings = false
    var failingStarts = 0
    var isStreamingModeOn = false
    var isStreaming = false
    var writes: [SonyCameraTunnelSetType] = []
}

@MainActor
private final class FakeConnection: SonyCameraConnection {
    var onNotification: ((CBUUID, Data) -> Void)?
    var onDisconnected: (() -> Void)?
    private let camera: FakeCamera
    private var isOpen = false
    private var isDestinationOpen = false
    private var response = Data()
    private var notifications: [Data] = []

    init(camera: FakeCamera) {
        self.camera = camera
    }

    func connect(deviceId _: UUID, timeout _: Double) async throws {
        isOpen = true
    }

    func disconnect() {
        isOpen = false
    }

    func isConnected() -> Bool {
        isOpen
    }

    func maximumWriteLength() -> Int {
        182
    }

    func subscribe(_: CBUUID, timeout _: Double) async throws {
        try checkIsOpen()
    }

    func clearNotifications(_: CBUUID) {
        notifications.removeAll()
    }

    func nextNotification(_: CBUUID, timeout _: Double) async throws -> Data {
        try checkIsOpen()
        guard !notifications.isEmpty else {
            throw "No notification"
        }
        return notifications.removeFirst()
    }

    func read(_ id: CBUUID, timeout _: Double) async throws -> Data {
        try checkIsOpen()
        switch id {
        case sonyCameraTunnelSessionId:
            return Data([1, 1])
        case sonyCameraStatusId:
            return Data([3, 0, 7, camera.isStreaming ? 1 : 0, 3, 0, 9, camera.isStreamingModeOn ? 1 : 0])
        case sonyCameraNetworkId:
            return Data(camera.isWifiOn ? [9, 0, 0, 2, 2, 4] + Array("null".utf8) : [4, 0, 0, 2, 1])
        case sonyCameraBatteryId:
            return Data()
        case getResponseId:
            return response
        default:
            throw "Unexpected read \(id)"
        }
    }

    func write(_ id: CBUUID, _ data: Data) async throws {
        try checkIsOpen()
        guard id != sonyCameraControlId else {
            return
        }
        let frame = try SonyCameraTunnelFrame(data: data)
        switch frame.operation {
        case .get:
            guard let type = SonyCameraTunnelGetType(rawValue: frame.type) else {
                throw "Unknown ATT error"
            }
            response = pack(frame, body: get(type))
        case .open:
            notifications.append(pack(frame, body: Data([2, 0xBB, 0x23])))
        case .set:
            let type = try #require(SonyCameraTunnelSetType(rawValue: frame.type))
            let code = try set(type, frame.body)
            notifications.append(pack(frame, body: Data([code == 0 ? 0 : 1, code, 0, 0, 0])))
        case .notification:
            throw "Unexpected operation"
        }
    }

    private func checkIsOpen() throws {
        guard isOpen else {
            throw CancellationError()
        }
    }

    private func pack(_ frame: SonyCameraTunnelFrame, body: Data) -> Data {
        SonyCameraTunnelFrame(
            operation: frame.operation,
            type: frame.type,
            sessionId: frame.sessionId,
            body: body
        ).pack()
    }

    private func get(_ type: SonyCameraTunnelGetType) -> Data {
        switch type {
        case .functions:
            Data(camera.isWifiSettable ? [0, 2, 0, 1, 0, 3] : [0, 2, 0, 1])
        case .url:
            Data(camera.url.utf8)
        case .resolution:
            Data([camera.resolution, 0x0F])
        case .fps:
            Data([camera.fps, 0x0A])
        case .bitrate:
            Data([UInt8(camera.bitrate >> 8), UInt8(camera.bitrate & 0xFF), 0x01, 0x0E, 0x00, 0x2D])
        case .port:
            Data([1, 0, 0])
        case .latency:
            Data([0x00, 0xC8, 0x03, 0xE8, 0x00, 0x14])
        }
    }

    private func set(_ type: SonyCameraTunnelSetType, _ body: Data) throws -> UInt8 {
        camera.writes.append(type)
        switch type {
        case .imageQuality:
            guard !camera.isRejectingSettings else {
                return 1
            }
            camera.imageQuality = body[0]
        case .resolution, .fps, .bitrate:
            guard camera.imageQuality == sonyCameraCustomImageQuality else {
                return 1
            }
            setCustom(type, body)
        case .openDestination:
            guard !camera.isWifiOn else {
                return 1
            }
            isDestinationOpen = true
        case .url, .streamKey, .port, .latency:
            guard isDestinationOpen else {
                throw "Unknown ATT error"
            }
            setDestination(type, body)
        case .streamingMode:
            if body[0] == sonyCameraOn, let code = camera.streamingModeRefusalCode {
                return code
            }
            camera.isStreamingModeOn = body[0] == sonyCameraOn
        case .wifi:
            camera.isWifiOn = body[0] == sonyCameraOn
        case .streaming:
            guard camera.isStreamingModeOn else {
                return 1
            }
            startOrStop(isOn: body[0] == sonyCameraOn)
        }
        return 0
    }

    private func setCustom(_ type: SonyCameraTunnelSetType, _ body: Data) {
        switch type {
        case .resolution:
            camera.resolution = body[0]
        case .fps:
            camera.fps = body[0]
        default:
            camera.bitrate = UInt16(body[0]) << 8 | UInt16(body[1])
        }
    }

    private func setDestination(_ type: SonyCameraTunnelSetType, _ body: Data) {
        switch type {
        case .url:
            camera.url = String(bytes: body, encoding: .utf8) ?? ""
        case .streamKey:
            camera.streamKey = String(bytes: body, encoding: .utf8) ?? ""
        default:
            break
        }
    }

    private func startOrStop(isOn: Bool) {
        if isOn, !camera.isWifiOn || camera.failingStarts > 0 {
            camera.failingStarts -= 1
            onNotification?(sonyCameraTunnelNotificationId, SonyCameraTunnelFrame(
                operation: .notification,
                type: sonyCameraTunnelStreamErrorType,
                sessionId: 0,
                body: Data([1, 1, 0, 0, 0])
            ).pack())
        } else {
            camera.isStreaming = isOn
            onNotification?(sonyCameraStatusId, Data([3, 0, 7, isOn ? 1 : 0]))
        }
    }
}

@MainActor
private final class User: SonyCameraDeviceDelegate {
    let camera: FakeCamera
    var states: [SonyCameraDeviceState] = []
    var writtenStreamKey: String?
    var settingsRejectedCount = 0
    var isTogglingWifi = true

    init(camera: FakeCamera) {
        self.camera = camera
    }

    func sonyCameraDeviceState(_: SonyCameraDevice, state: SonyCameraDeviceState) {
        states.append(state)
        switch state {
        case .waitingForWifiOff where isTogglingWifi:
            camera.isWifiOn = false
        case .waitingForWifiOn where isTogglingWifi:
            camera.isWifiOn = true
            camera.failingStarts = 2
        case .refusingToStream:
            camera.streamingModeRefusalCode = nil
        default:
            break
        }
    }

    func sonyCameraDeviceUrl(_: SonyCameraDevice, url _: String) {}

    func sonyCameraDeviceStreamKeyWritten(_: SonyCameraDevice, streamKey: String) {
        writtenStreamKey = streamKey
    }

    func sonyCameraDeviceBattery(_: SonyCameraDevice, percentage _: Int) {}

    func sonyCameraDeviceNetwork(_: SonyCameraDevice, network _: SonyCameraNetwork) {}

    func sonyCameraDeviceSettingsRejected(_: SonyCameraDevice) {
        settingsRejectedCount += 1
    }

    func waitFor(_ expected: [SonyCameraDeviceState]) async throws {
        for _ in 0 ..< 1000 {
            if let state = states.last, expected.contains(state) {
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

@MainActor
struct SonyCameraDeviceSuite {
    private let camera = FakeCamera()
    private let user: User
    private let device: SonyCameraDevice
    private let settings = SonyCameraStreamSettings(
        resolution: .r1080p,
        fps: .high,
        bitrate: 9_000_000,
        destination: SonyCameraDestination(url: url, streamKey: "key")
    )

    init() {
        let camera = camera
        user = User(camera: camera)
        device = SonyCameraDevice(
            createConnection: { FakeConnection(camera: camera) },
            pollInterval: 0.01
        )
        device.delegate = user
    }

    @Test
    func newCameraWithPresetImageQuality() async throws {
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(user.states.filter { $0 == .waitingForWifiOff }.count == 1)
        #expect(user.states.filter { $0 == .waitingForWifiOn }.count == 1)
        #expect(camera.url == url)
        #expect(camera.streamKey == "key")
        #expect(user.writtenStreamKey == "key")
        #expect(camera.imageQuality == sonyCameraCustomImageQuality)
        #expect(camera.resolution == 3)
        #expect(camera.fps == 2)
        #expect(camera.bitrate == 90)
        #expect(user.settingsRejectedCount == 0)
    }

    @Test
    func wifiIsTurnedOffAndOnByMoblin() async throws {
        user.isTogglingWifi = false
        camera.isWifiSettable = true
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(camera.url == url)
        #expect(camera.isWifiOn)
        #expect(camera.writes.filter { $0 == .wifi }.count == 2)
    }

    @Test(arguments: ["key", nil])
    func alreadyWritten(writtenStreamKey: String?) async throws {
        camera.url = url
        camera.fps = 2
        camera.bitrate = 90
        var settings = settings
        settings.writtenStreamKey = writtenStreamKey
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states == [.connecting, .startingStream, .streaming])
        #expect(camera.writes == [.streamingMode, .streaming])
    }

    @Test
    func differentStreamKeyIsWritten() async throws {
        camera.url = url
        var settings = settings
        settings.writtenStreamKey = "old"
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(camera.streamKey == "key")
    }

    @Test
    func unknownStreamKeyIsRewrittenWhenAsked() async throws {
        camera.url = url
        var settings = settings
        settings.rewriteDestination = true
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(camera.streamKey == "key")
    }

    @Test
    func changedSettingsAreWrittenWithWifiOn() async throws {
        camera.url = url
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(!user.states.contains(.waitingForWifiOff))
        #expect(camera.bitrate == 90)
    }

    @Test
    func rejectedSettingsDoNotPreventStreaming() async throws {
        camera.isRejectingSettings = true
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(user.settingsRejectedCount == 1)
        #expect(camera.url == url)
        device.stopLiveStream(turnOffStreamingMode: true)
        try await user.waitFor([.idle])
        user.states.removeAll()
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(!user.states.contains(.waitingForWifiOff))
        #expect(user.settingsRejectedCount == 1)
    }

    @Test(arguments: [(11, .other(11)), (255, .remoteShooting)]
        as [(UInt8, SonyCameraRefusalReason)])
    func refusingToStream(code: UInt8, reason: SonyCameraRefusalReason) async throws {
        camera.url = url
        camera.streamingModeRefusalCode = code
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        #expect(user.states.last == .streaming)
        #expect(user.states.contains(.refusingToStream(reason)))
    }

    @Test(arguments: [(true, false), (false, true)])
    func stop(turnOffStreamingMode: Bool, isStreamingModeOn: Bool) async throws {
        camera.url = url
        device.startLiveStream(deviceId: UUID(), settings: settings)
        try await user.waitFor([.streaming, .failed])
        device.stopLiveStream(turnOffStreamingMode: turnOffStreamingMode)
        try await user.waitFor([.idle])
        #expect(user.states.last == .idle)
        #expect(!camera.isStreaming)
        #expect(camera.isStreamingModeOn == isStreamingModeOn)
    }
}
