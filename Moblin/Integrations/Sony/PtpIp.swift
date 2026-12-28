import Foundation

let ptpIpHeaderSize = 8
private let ptpIpMaximumPacketSize = 64 * 1024 * 1024
private let ptpIpVersion: UInt32 = 0x0001_0000

enum PtpIpPacketType: UInt32 {
    case initCommandRequest = 1
    case initCommandAck = 2
    case initEventRequest = 3
    case initEventAck = 4
    case initFail = 5
    case operationRequest = 6
    case operationResponse = 7
    case event = 8
    case startData = 9
    case data = 10
    case cancel = 11
    case endData = 12
    case probeRequest = 13
    case probeResponse = 14
}

struct PtpIpHeader: Equatable {
    let type: PtpIpPacketType
    let payloadSize: Int

    init(data: Data) throws {
        let reader = ByteReader(data: data)
        let size = try Int(reader.readUInt32Le())
        let type = try reader.readUInt32Le()
        guard size >= ptpIpHeaderSize, size <= ptpIpMaximumPacketSize else {
            throw "Bad PTP/IP packet size \(size)"
        }
        guard let type = PtpIpPacketType(rawValue: type) else {
            throw "Unknown PTP/IP packet type \(type)"
        }
        self.type = type
        payloadSize = size - ptpIpHeaderSize
    }
}

struct PtpIpInitCommandAck: Equatable {
    let connectionNumber: UInt32
    let name: String

    init(payload: Data) throws {
        let reader = ByteReader(data: payload)
        connectionNumber = try reader.readUInt32Le()
        try reader.skipBytes(16)
        name = try readNullTerminatedUtf16(reader: reader)
    }
}

struct PtpIpOperationResponse: Equatable {
    let code: UInt16
    let transactionId: UInt32
    let parameters: [UInt32]

    init(payload: Data) throws {
        let reader = ByteReader(data: payload)
        code = try reader.readUInt16Le()
        transactionId = try reader.readUInt32Le()
        var parameters: [UInt32] = []
        while reader.bytesAvailable >= 4 {
            try parameters.append(reader.readUInt32Le())
        }
        self.parameters = parameters
    }
}

func packPtpIp(type: PtpIpPacketType, payload: Data = Data()) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(UInt32(ptpIpHeaderSize + payload.count))
    writer.writeUInt32Le(type.rawValue)
    writer.writeBytes(payload)
    return writer.data
}

func packPtpIpInitCommandRequest(id: UUID, name: String) -> Data {
    let writer = ByteWriter()
    writer.writeBytes(withUnsafeBytes(of: id.uuid) { Data($0) })
    for unit in name.utf16 {
        writer.writeUInt16Le(unit)
    }
    writer.writeUInt16Le(0)
    writer.writeUInt32Le(ptpIpVersion)
    return packPtpIp(type: .initCommandRequest, payload: writer.data)
}

func packPtpIpInitEventRequest(connectionNumber: UInt32) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(connectionNumber)
    return packPtpIp(type: .initEventRequest, payload: writer.data)
}

func packPtpIpOperation(code: UInt16, transactionId: UInt32, parameters: [UInt32], data: Data?) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(data == nil ? 1 : 2)
    writer.writeUInt16Le(code)
    writer.writeUInt32Le(transactionId)
    for parameter in parameters {
        writer.writeUInt32Le(parameter)
    }
    var packets = packPtpIp(type: .operationRequest, payload: writer.data)
    guard let data else {
        return packets
    }
    let startWriter = ByteWriter()
    startWriter.writeUInt32Le(transactionId)
    startWriter.writeUInt64Le(UInt64(data.count))
    packets += packPtpIp(type: .startData, payload: startWriter.data)
    let endWriter = ByteWriter()
    endWriter.writeUInt32Le(transactionId)
    endWriter.writeBytes(data)
    packets += packPtpIp(type: .endData, payload: endWriter.data)
    return packets
}

private func readNullTerminatedUtf16(reader: ByteReader) throws -> String {
    var units: [UInt16] = []
    while true {
        let unit = try reader.readUInt16Le()
        if unit == 0 {
            return String(decoding: units, as: UTF16.self)
        }
        units.append(unit)
    }
}
