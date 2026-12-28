import CoreBluetooth
import Foundation

nonisolated(unsafe) let sonyCameraControlServiceId = CBUUID(string: "8000CC00-CC00-FFFF-FFFF-FFFFFFFFFFFF")
nonisolated(unsafe) let sonyCameraPairingServiceId = CBUUID(string: "8000EE00-EE00-FFFF-FFFF-FFFFFFFFFFFF")
nonisolated(unsafe) let sonyCameraTunnelServiceId = CBUUID(string: "8000BB00-BB00-FFFF-FFFF-FFFFFFFFFFFF")
nonisolated(unsafe) let sonyCameraControlId = CBUUID(string: "CC02")
nonisolated(unsafe) let sonyCameraStatusId = CBUUID(string: "CC09")
nonisolated(unsafe) let sonyCameraBatteryId = CBUUID(string: "CC10")
nonisolated(unsafe) let sonyCameraNetworkId = CBUUID(string: "CCA1")
nonisolated(unsafe) let sonyCameraPairingCommandId = CBUUID(string: "EE01")
nonisolated(unsafe) let sonyCameraPairingResultId = CBUUID(string: "EE03")
nonisolated(unsafe) let sonyCameraTunnelGetId = CBUUID(string: "BB01")
nonisolated(unsafe) let sonyCameraTunnelGetResponseId = CBUUID(string: "BB02")
nonisolated(unsafe) let sonyCameraTunnelSetId = CBUUID(string: "BB03")
nonisolated(unsafe) let sonyCameraTunnelSetResponseId = CBUUID(string: "BB04")
nonisolated(unsafe) let sonyCameraTunnelNotificationId = CBUUID(string: "BB08")
nonisolated(unsafe) let sonyCameraTunnelSessionId = CBUUID(string: "BB21")

let sonyCameraStayAwakeCommand = Data([0x03, 0x08, 0x10, 0x00])
let sonyCameraPairingCommand = Data([0x06, 0x08, 0x01, 0x00, 0x00, 0x00, 0x00])
let sonyCameraTunnelClientName = Data("CAApp".utf8)
let sonyCameraCustomImageQuality: UInt8 = 4
let sonyCameraOn: UInt8 = 1
let sonyCameraOff: UInt8 = 2

enum SonyCameraTunnelOperation: UInt16 {
    case get = 0x0001
    case set = 0x4001
    case open = 0x4002
    case notification = 0x8001
}

enum SonyCameraTunnelGetType: UInt32 {
    case url = 7
    case resolution = 8
    case fps = 9
    case bitrate = 10
    case port = 14
    case latency = 15
}

enum SonyCameraTunnelSetType: UInt32 {
    case imageQuality = 1
    case resolution = 2
    case fps = 3
    case bitrate = 4
    case openDestination = 5
    case url = 7
    case streamKey = 8
    case port = 9
    case latency = 10
    case streamingMode = 0x11
    case streaming = 0x12
}

let sonyCameraTunnelOpenType: UInt32 = 1
let sonyCameraTunnelStreamErrorType: UInt32 = 4

struct SonyCameraTunnelFrame: Equatable {
    let operation: SonyCameraTunnelOperation
    let type: UInt32
    let sessionId: UInt8
    let body: Data

    init(operation: SonyCameraTunnelOperation, type: UInt32, sessionId: UInt8, body: Data = Data()) {
        self.operation = operation
        self.type = type
        self.sessionId = sessionId
        self.body = body
    }

    init(data: Data) throws {
        let reader = ByteReader(data: Data(data))
        let length = try Int(reader.readUInt8())
        guard length == data.count - 1 else {
            throw "Bad Sony camera frame length \(length)"
        }
        guard let operation = try SonyCameraTunnelOperation(rawValue: reader.readUInt16()) else {
            throw "Unknown Sony camera frame operation"
        }
        let fragmentCount = try reader.readUInt8()
        let fragmentNumber = try reader.readUInt8()
        guard fragmentCount == 1, fragmentNumber == 1 else {
            throw "Fragmented Sony camera frame"
        }
        self.operation = operation
        type = try reader.readUInt32()
        sessionId = try reader.readUInt8()
        try reader.skipBytes(3)
        body = try reader.readBytes(reader.bytesAvailable)
    }

    func pack() -> Data {
        let writer = ByteWriter()
        writer.writeUInt8(UInt8(12 + body.count))
        writer.writeUInt16(operation.rawValue)
        writer.writeUInt8(1)
        writer.writeUInt8(1)
        writer.writeUInt32(type)
        writer.writeUInt8(sessionId)
        writer.writeBytes(Data(count: 3))
        writer.writeBytes(body)
        return writer.data
    }
}

struct SonyCameraChoice: Equatable {
    let current: UInt8
    let supported: UInt8

    init(body: Data) throws {
        let reader = ByteReader(data: body)
        current = try reader.readUInt8()
        supported = try reader.readUInt8()
    }

    func isSupported(_ value: UInt8) -> Bool {
        (1 ... 8).contains(value) && supported & (1 << (value - 1)) != 0
    }
}

struct SonyCameraBitrate: Equatable {
    private static let unit: UInt32 = 100_000
    let current: UInt32
    let maximum: UInt32
    let minimum: UInt32

    init(body: Data) throws {
        let reader = ByteReader(data: body)
        current = try UInt32(reader.readUInt16()) * Self.unit
        maximum = try UInt32(reader.readUInt16()) * Self.unit
        minimum = try UInt32(reader.readUInt16()) * Self.unit
    }

    func closest(bitrate: UInt32) -> UInt32 {
        max(min(bitrate, maximum), minimum) / Self.unit * Self.unit
    }

    func pack(bitrate: UInt32) -> Data {
        let writer = ByteWriter()
        writer.writeUInt16(UInt16(closest(bitrate: bitrate) / Self.unit))
        return writer.data
    }
}

enum SonyCameraRefusalReason: Equatable {
    case noMemoryCard
    case memoryCard
    case lens
    case temperature
    case remoteShooting
    case other(UInt8)

    init(response: Data) {
        let code = response.dropFirst().first ?? 0
        self = switch code {
        case 3 ... 6, 9 ... 10:
            .lens
        case 8:
            .temperature
        case 11:
            .noMemoryCard
        case 12 ... 22, 25:
            .memoryCard
        case 255:
            .remoteShooting
        default:
            .other(code)
        }
    }

    func isSpecific() -> Bool {
        switch self {
        case .noMemoryCard, .memoryCard, .lens, .temperature:
            true
        case .remoteShooting, .other:
            false
        }
    }

    func toString() -> String {
        switch self {
        case .noMemoryCard:
            String(localized: """
            Insert a memory card in the camera, or turn off Movie Rec During Streaming in its network menu
            """)
        case .memoryCard:
            String(localized: "Check the memory card in the camera")
        case .lens:
            String(localized: "Check the lens on the camera")
        case .temperature:
            String(localized: "The camera is too hot")
        case .remoteShooting:
            String(localized: "Check that Remote Shooting is off on the camera")
        case let .other(code):
            String(localized: "The camera refuses to stream (code \(Int(code)))")
        }
    }
}

struct SonyCameraDestination: Equatable {
    let url: String
    let port: UInt16?
    let latency: UInt16?
    let streamKey: String

    init(url: String, port: UInt16? = nil, latency: UInt16? = nil, streamKey: String) {
        self.url = url
        self.port = port
        self.latency = latency
        self.streamKey = streamKey
    }

    init?(customUrl: String, latency: UInt16, streamKey: String) {
        guard var components = URLComponents(string: customUrl), components.host?.isEmpty == false else {
            return nil
        }
        switch components.scheme {
        case "rtmp", "rtmps":
            self.init(url: customUrl, streamKey: streamKey)
        case "srt":
            guard let port = components.port.flatMap({ UInt16(exactly: $0) }) else {
                return nil
            }
            let streamId = components.queryItems?.first { $0.name == "streamid" }?.value
            components.port = nil
            components.query = nil
            guard let url = components.string else {
                return nil
            }
            self.init(
                url: url,
                port: port,
                latency: latency,
                streamKey: streamKey.isEmpty ? streamId ?? "" : streamKey
            )
        default:
            return nil
        }
    }
}

struct SonyCameraLatency: Equatable {
    let current: UInt16
    let maximum: UInt16
    let minimum: UInt16

    init(body: Data) throws {
        let reader = ByteReader(data: body)
        current = try reader.readUInt16()
        maximum = try reader.readUInt16()
        minimum = try reader.readUInt16()
    }

    func closest(latency: UInt16) -> UInt16 {
        max(min(latency, maximum), minimum)
    }
}

func packSonyCameraLatency(_ latency: UInt16) -> Data {
    let writer = ByteWriter()
    writer.writeUInt16(latency)
    return writer.data
}

func parseSonyCameraPort(body: Data) throws -> UInt16? {
    let reader = ByteReader(data: body)
    let isSet = try reader.readUInt8() == 2
    let port = try reader.readUInt16()
    return isSet ? port : nil
}

func packSonyCameraPort(_ port: UInt16) -> Data {
    let writer = ByteWriter()
    writer.writeUInt8(1)
    writer.writeUInt16(port)
    return writer.data
}

struct SonyCameraNetwork: Equatable {
    let isOn: Bool
    let ssid: String?

    init(isOn: Bool, ssid: String?) {
        self.isOn = isOn
        self.ssid = ssid
    }

    init?(data: Data) {
        let data = Data(data)
        guard data.count >= 5, data[0] == data.count - 1 else {
            return nil
        }
        isOn = data[4] == 2
        if isOn, data.count >= 6, data.count == 6 + Int(data[5]) {
            let name = String(bytes: data.suffix(from: 6), encoding: .utf8) ?? ""
            ssid = ["", "null"].contains(name) ? nil : name
        } else {
            ssid = nil
        }
    }
}

struct SonyCameraStatus: Equatable {
    var streaming: Bool?
    var recording: Bool?
    var streamingMode: Bool?

    init(data: Data) {
        let data = Data(data)
        var offset = 0
        while offset < data.count {
            let end = offset + Int(data[offset]) + 1
            guard end <= data.count, end >= offset + 4 else {
                return
            }
            let value = data[offset + 3] == 1
            switch UInt16(data[offset + 1]) << 8 | UInt16(data[offset + 2]) {
            case 7:
                streaming = value
            case 8:
                recording = value
            case 9:
                streamingMode = value
            default:
                break
            }
            offset = end
        }
    }
}

func isSonyCameraStreamErrorFatal(body: Data) -> Bool {
    body.first == 1
}

func parseSonyCameraBatteryPercentage(data: Data) -> Int? {
    let data = Data(data)
    guard data.count >= 14, data[0] == data.count - 1 else {
        return nil
    }
    let percentage = Int(data.getFourBytesBe(offset: 10))
    return (0 ... 100).contains(percentage) ? percentage : nil
}

func parseSonyCameraPairingResult(data: Data) -> Bool? {
    let data = Data(data)
    guard data.count == 8, data[0] == 7, data[2] == 0, data[3] == 2 else {
        return nil
    }
    return data.getFourBytesBe(offset: 4) == 1
}

func isSonyCamera(manufacturerData: Data) -> Bool {
    manufacturerData.starts(with: [0x2D, 0x01, 0x03, 0x00])
}
