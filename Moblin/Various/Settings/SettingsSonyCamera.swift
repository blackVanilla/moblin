import Foundation

enum SettingsSonyCameraProtocol: String, CaseIterable, Codable {
    case rtmp = "RTMP"
    case srt = "SRT"

    init(from decoder: any Decoder) throws {
        self = try Self(rawValue: decoder.singleValueContainer().decode(RawValue.self)) ?? .rtmp
    }
}

enum SettingsSonyCameraResolution: String, CaseIterable, Codable {
    case r2160p = "2160p"
    case r1440p = "1440p"
    case r1080p = "1080p"
    case r720p = "720p"

    init(from decoder: any Decoder) throws {
        self = try Self(rawValue: decoder.singleValueContainer().decode(RawValue.self)) ?? .r1080p
    }

    func toSonyCamera() -> UInt8 {
        switch self {
        case .r2160p:
            1
        case .r1440p:
            2
        case .r1080p:
            3
        case .r720p:
            4
        }
    }
}

enum SettingsSonyCameraFps: String, CaseIterable, Codable {
    case low = "Low"
    case high = "High"

    init(from decoder: any Decoder) throws {
        self = try Self(rawValue: decoder.singleValueContainer().decode(RawValue.self)) ?? .low
    }

    func toString() -> String {
        switch self {
        case .low:
            "25/30"
        case .high:
            "50/60"
        }
    }

    func toSonyCamera(choice: SonyCameraChoice) -> UInt8? {
        let values: [UInt8] = switch self {
        case .low:
            [3, 4, 1, 2]
        case .high:
            [1, 2, 3, 4]
        }
        return values.first { choice.isSupported($0) }
    }
}

let sonyCameraBitrates: [UInt32] = [
    38_000_000,
    30_000_000,
    25_000_000,
    20_000_000,
    15_000_000,
    12_000_000,
    9_000_000,
    6_000_000,
    4_500_000,
    3_000_000,
    1_500_000,
]

class SettingsSonyCamera: Codable, Identifiable, ObservableObject, Named {
    static let baseName = String(localized: "My camera")
    var id: UUID = .init()
    @Published var name: String = baseName
    @Published var bluetoothPeripheralName: String?
    @Published var bluetoothPeripheralId: UUID?
    @Published var urlType: SettingsDjiDeviceUrlType = .server
    @Published var serverProtocol: SettingsSonyCameraProtocol = .rtmp
    @Published var serverRtmpStreamId: UUID = .init()
    @Published var serverSrtStreamId: UUID = .init()
    @Published var serverAddress: String?
    @Published var customUrl: String = ""
    @Published var customStreamKey: String = ""
    @Published var srtLatency: UInt16 = 1000
    @Published var writtenStreamKey: String?
    @Published var resolution: SettingsSonyCameraResolution = .r1080p
    @Published var fps: SettingsSonyCameraFps = .low
    @Published var bitrate: UInt32 = 6_000_000
    @Published var autoRestartStream: Bool = false
    @Published var turnOffStreamingMode: Bool = true
    @Published var isStarted: Bool = false
    @Published var url: String = ""
    @Published var state: SonyCameraDeviceState?
    @Published var batteryPercentage: Int?
    @Published var network: SonyCameraNetwork?
    var rewriteDestination = false
    let autoRestartStreamTimer = MainTimer()

    init() {}

    enum CodingKeys: CodingKey {
        case id
        case name
        case bluetoothPeripheralName
        case bluetoothPeripheralId
        case urlType
        case serverProtocol
        case serverRtmpStreamId
        case serverSrtStreamId
        case serverAddress
        case customUrl
        case customStreamKey
        case srtLatency
        case writtenStreamKey
        case resolution
        case fps
        case bitrate
        case autoRestartStream
        case turnOffStreamingMode
        case isStarted
        case url
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(.id, id)
        try container.encode(.name, name)
        try container.encode(.bluetoothPeripheralName, bluetoothPeripheralName)
        try container.encode(.bluetoothPeripheralId, bluetoothPeripheralId)
        try container.encode(.urlType, urlType)
        try container.encode(.serverProtocol, serverProtocol)
        try container.encode(.serverRtmpStreamId, serverRtmpStreamId)
        try container.encode(.serverSrtStreamId, serverSrtStreamId)
        try container.encode(.serverAddress, serverAddress)
        try container.encode(.customUrl, customUrl)
        try container.encode(.customStreamKey, customStreamKey)
        try container.encode(.srtLatency, srtLatency)
        try container.encode(.writtenStreamKey, writtenStreamKey)
        try container.encode(.resolution, resolution)
        try container.encode(.fps, fps)
        try container.encode(.bitrate, bitrate)
        try container.encode(.autoRestartStream, autoRestartStream)
        try container.encode(.turnOffStreamingMode, turnOffStreamingMode)
        try container.encode(.isStarted, isStarted)
        try container.encode(.url, url)
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.decode(.id, UUID.self, .init())
        name = container.decode(.name, String.self, Self.baseName)
        bluetoothPeripheralName = try? container.decode(String.self, forKey: .bluetoothPeripheralName)
        bluetoothPeripheralId = try? container.decode(UUID.self, forKey: .bluetoothPeripheralId)
        urlType = container.decode(.urlType, SettingsDjiDeviceUrlType.self, .server)
        serverProtocol = container.decode(.serverProtocol, SettingsSonyCameraProtocol.self, .rtmp)
        serverRtmpStreamId = container.decode(.serverRtmpStreamId, UUID.self, .init())
        serverSrtStreamId = container.decode(.serverSrtStreamId, UUID.self, .init())
        serverAddress = container.decode(.serverAddress, String?.self, nil)
        customUrl = container.decode(.customUrl, String.self, "")
        customStreamKey = container.decode(.customStreamKey, String.self, "")
        srtLatency = container.decode(.srtLatency, UInt16.self, 1000)
        writtenStreamKey = container.decode(.writtenStreamKey, String?.self, nil)
        resolution = container.decode(.resolution, SettingsSonyCameraResolution.self, .r1080p)
        fps = container.decode(.fps, SettingsSonyCameraFps.self, .low)
        bitrate = container.decode(.bitrate, UInt32.self, 6_000_000)
        autoRestartStream = container.decode(.autoRestartStream, Bool.self, false)
        turnOffStreamingMode = container.decode(.turnOffStreamingMode, Bool.self, true)
        isStarted = container.decode(.isStarted, Bool.self, false)
        url = container.decode(.url, String.self, "")
    }

    func canStartLive() -> Bool {
        guard bluetoothPeripheralId != nil else {
            return false
        }
        switch urlType {
        case .server:
            return true
        case .custom:
            return customDestination() != nil
        }
    }

    func customDestination() -> SonyCameraDestination? {
        SonyCameraDestination(customUrl: customUrl, latency: srtLatency, streamKey: customStreamKey)
    }

    func isStreamingTo(rtmpServerStreamId: UUID) -> Bool {
        urlType == .server && serverProtocol == .rtmp && serverRtmpStreamId == rtmpServerStreamId
    }

    func isSrt() -> Bool {
        switch urlType {
        case .server:
            serverProtocol == .srt
        case .custom:
            customDestination()?.latency != nil
        }
    }

    func streamSettings(destination: SonyCameraDestination) -> SonyCameraStreamSettings {
        .init(
            resolution: resolution,
            fps: fps,
            bitrate: bitrate,
            destination: destination,
            writtenStreamKey: writtenStreamKey,
            rewriteDestination: rewriteDestination,
            turnOffStreamingMode: turnOffStreamingMode
        )
    }
}

class SettingsSonyCameras: Codable, ObservableObject {
    @Published var devices: [SettingsSonyCamera] = []
    @Published var usbEnabled: Bool = false
    @Published var usbVideo: Bool = true

    init() {}

    enum CodingKeys: CodingKey {
        case devices
        case usbEnabled
        case usbVideo
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(.devices, devices)
        try container.encode(.usbEnabled, usbEnabled)
        try container.encode(.usbVideo, usbVideo)
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        devices = container.decode(.devices, [SettingsSonyCamera].self, [])
        usbEnabled = container.decode(.usbEnabled, Bool.self, false)
        usbVideo = container.decode(.usbVideo, Bool.self, true)
    }
}
