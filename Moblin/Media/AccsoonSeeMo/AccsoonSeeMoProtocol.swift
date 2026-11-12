import Foundation

private let usbFrameMagic: UInt32 = 0x7885_EAC6
private let usbFrameTypeRtms: UInt8 = 2
private let usbFrameHeaderSize = 8
private let rtmsFrameMagic: UInt32 = 0x7877_6E93
private let rtmsFrameVersion: UInt8 = 1
private let rtmsFrameChannelCommon: UInt8 = 0xFF
private let rtmsFrameTypeCommand: UInt8 = 0
private let rtmsFrameTypeMessage: UInt8 = 1
private let rtmsClientUid: UInt32 = 0x4D6F_626C
private let rtmsChannelMask: UInt8 = 1
private let rtmsMessageChannel: UInt8 = 0
private let rtmsMessageSubChannelVideo: UInt8 = 0
private let rtmsMessageSubChannelAudio: UInt8 = 1
private let videoFrameTypeConfiguration: UInt16 = 0xFF64

private enum RtmsCommand: UInt16 {
    case connect = 0x14
    case disconnect = 0x16
    case probe = 0x17
    case profile = 0x18
    case beacon = 0x28
}

struct AccsoonSeeMoVideoFrame {
    let timestamp: UInt64
    let sequence: UInt32
    let isConfiguration: Bool
    let data: Data
}

struct AccsoonSeeMoAudioFrame {
    let timestamp: UInt64
    let data: Data
}

protocol AccsoonSeeMoProtocolDelegate: AnyObject {
    func accsoonSeeMoProtocolSend(data: Data)
    func accsoonSeeMoProtocolVideo(frame: AccsoonSeeMoVideoFrame)
    func accsoonSeeMoProtocolAudio(frame: AccsoonSeeMoAudioFrame)
}

private struct MessageAssembler {
    private var messageId: UInt32 = 0
    private var numberOfFragments = 0
    private var nextFragment = 0
    private var data = Data()
    private var latestMessageIds: [UInt32] = []

    mutating func append(messageId: UInt32, numberOfFragments: Int, fragment: Int, payload: Data) -> Data? {
        guard !latestMessageIds.contains(messageId) else {
            return nil
        }
        if fragment == 0 {
            self.messageId = messageId
            self.numberOfFragments = numberOfFragments
            nextFragment = 1
            data = payload
        } else if messageId == self.messageId, fragment == nextFragment {
            nextFragment += 1
            data += payload
        } else {
            self.numberOfFragments = 0
            return nil
        }
        guard self.numberOfFragments > 0, nextFragment == self.numberOfFragments else {
            return nil
        }
        self.numberOfFragments = 0
        latestMessageIds.append(messageId)
        if latestMessageIds.count > 8 {
            latestMessageIds.removeFirst()
        }
        return data
    }
}

class AccsoonSeeMoProtocol {
    weak var delegate: (any AccsoonSeeMoProtocolDelegate)?
    private var buffer = Data()
    private var connected = false
    private var latestProbeTime: ContinuousClock.Instant?
    private var latestConnectTime: ContinuousClock.Instant?
    private var video = MessageAssembler()
    private var audio = MessageAssembler()

    func handleData(data: Data, now: ContinuousClock.Instant) {
        buffer += data
        var offset = 0
        while buffer.count - offset >= usbFrameHeaderSize {
            guard buffer.getFourBytesLe(offset: offset) == usbFrameMagic else {
                offset += 1
                continue
            }
            let length = Int(buffer[offset + 6]) | Int(buffer[offset + 7]) << 8
            let endOffset = offset + usbFrameHeaderSize + length
            guard buffer.count >= endOffset else {
                break
            }
            if buffer[offset + 4] == usbFrameTypeRtms {
                let frame = buffer.subdata(in: offset + usbFrameHeaderSize ..< endOffset)
                handleRtmsFrame(frame: frame, now: now)
            }
            offset = endOffset
        }
        buffer = buffer.subdata(in: offset ..< buffer.count)
    }

    func periodic(now: ContinuousClock.Instant) {
        guard connected, let latestConnectTime, latestConnectTime.duration(to: now) >= .seconds(1) else {
            return
        }
        sendConnect(now: now)
    }

    func disconnect() {
        guard connected else {
            return
        }
        connected = false
        sendCommand(command: .disconnect, payload: Data([0]))
    }

    private func handleRtmsFrame(frame: Data, now: ContinuousClock.Instant) {
        let reader = ByteReader(data: frame)
        do {
            guard try reader.readUInt32Le() == rtmsFrameMagic else {
                return
            }
            try reader.skipBytes(6)
            let type = try reader.readUInt8()
            try reader.skipBytes(1)
            switch type {
            case rtmsFrameTypeCommand:
                try handleCommand(reader: reader, now: now)
            case rtmsFrameTypeMessage:
                try handleMessage(reader: reader)
            default:
                break
            }
        } catch {}
    }

    private func handleCommand(reader: ByteReader, now: ContinuousClock.Instant) throws {
        switch try RtmsCommand(rawValue: reader.readUInt16Le()) {
        case .beacon:
            handleBeacon(now: now)
        case .profile:
            handleProfile(now: now)
        default:
            break
        }
    }

    private func handleBeacon(now: ContinuousClock.Instant) {
        guard !connected else {
            return
        }
        if let latestProbeTime, latestProbeTime.duration(to: now) < .milliseconds(500) {
            return
        }
        latestProbeTime = now
        sendCommand(command: .probe)
    }

    private func handleProfile(now: ContinuousClock.Instant) {
        guard !connected else {
            return
        }
        connected = true
        sendConnect(now: now)
    }

    private func handleMessage(reader: ByteReader) throws {
        let messageId = try reader.readUInt32Le()
        let numberOfFragments = try Int(reader.readUInt16Le())
        let fragment = try Int(reader.readUInt16Le())
        let channel = try reader.readUInt8()
        let subChannel = try reader.readUInt8()
        try reader.skipBytes(2)
        guard channel == rtmsMessageChannel else {
            return
        }
        let payload = try reader.readBytes(reader.bytesAvailable)
        switch subChannel {
        case rtmsMessageSubChannelVideo:
            if let message = video.append(messageId: messageId,
                                          numberOfFragments: numberOfFragments,
                                          fragment: fragment,
                                          payload: payload)
            {
                try handleVideoMessage(message: message)
            }
        case rtmsMessageSubChannelAudio:
            if let message = audio.append(messageId: messageId,
                                          numberOfFragments: numberOfFragments,
                                          fragment: fragment,
                                          payload: payload)
            {
                try handleAudioMessage(message: message)
            }
        default:
            break
        }
    }

    private func handleVideoMessage(message: Data) throws {
        let reader = ByteReader(data: message)
        let timestamp = try readUInt64Le(reader: reader)
        try reader.skipBytes(2)
        let frameType = try reader.readUInt16Le()
        try reader.skipBytes(4)
        let sequence = try reader.readUInt32Le()
        let length = try Int(reader.readUInt32Le())
        let data = try reader.readBytes(min(length, reader.bytesAvailable))
        delegate?.accsoonSeeMoProtocolVideo(frame: .init(
            timestamp: timestamp,
            sequence: sequence,
            isConfiguration: frameType == videoFrameTypeConfiguration,
            data: data
        ))
    }

    private func handleAudioMessage(message: Data) throws {
        let reader = ByteReader(data: message)
        let timestamp = try readUInt64Le(reader: reader)
        try reader.skipBytes(10)
        let length = try Int(reader.readUInt32Le())
        let data = try reader.readBytes(min(length, reader.bytesAvailable))
        delegate?.accsoonSeeMoProtocolAudio(frame: .init(timestamp: timestamp, data: data))
    }

    private func readUInt64Le(reader: ByteReader) throws -> UInt64 {
        let low = try reader.readUInt32Le()
        let high = try reader.readUInt32Le()
        return UInt64(high) << 32 | UInt64(low)
    }

    private func sendConnect(now: ContinuousClock.Instant) {
        latestConnectTime = now
        sendCommand(command: .connect, payload: Data([rtmsChannelMask]))
    }

    private func sendCommand(command: RtmsCommand, payload: Data = Data()) {
        let frame = ByteWriter()
        frame.writeUInt32Le(rtmsFrameMagic)
        frame.writeUInt32Le(rtmsClientUid)
        frame.writeUInt8(rtmsFrameVersion)
        frame.writeUInt8(rtmsFrameChannelCommon)
        frame.writeUInt8(rtmsFrameTypeCommand)
        frame.writeUInt8(0)
        frame.writeUInt16Le(command.rawValue)
        frame.writeBytes(payload)
        let writer = ByteWriter()
        writer.writeUInt32Le(usbFrameMagic)
        writer.writeUInt8(usbFrameTypeRtms)
        writer.writeUInt8(0)
        writer.writeUInt16Le(UInt16(frame.data.count))
        writer.writeBytes(frame.data)
        delegate?.accsoonSeeMoProtocolSend(data: writer.data)
    }
}
