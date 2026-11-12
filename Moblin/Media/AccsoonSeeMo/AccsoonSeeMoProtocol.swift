import Foundation

private let usbFrameMagic: UInt32 = 0x7885_EAC6
private let usbFrameTypeRtms: UInt8 = 2
private let usbFrameHeaderSize = 8
private let rtmsFrameMagic: UInt32 = 0x7877_6E93
private let rtmsFrameVersion: UInt8 = 1
private let rtmsFrameChannelCommon: UInt8 = 0xFF
private let rtmsFrameTypeCommand: UInt8 = 0
private let rtmsFrameTypeMessage: UInt8 = 1
private let rtmsFrameHeaderSize = 12
private let rtmsCommandHeaderSize = 2
private let rtmsMessageHeaderSize = 12
private let rtmsClientUid: UInt32 = 0x4D6F_626C
private let rtmsChannelMask: UInt8 = 1
private let rtmsMessageChannel: UInt8 = 0
private let rtmsMessageSubChannelVideo: UInt8 = 0
private let rtmsMessageSubChannelAudio: UInt8 = 1
private let videoMessageHeaderSize = 24
private let audioMessageHeaderSize = 22
private let videoFrameTypeConfiguration: UInt16 = 0xFF64
private let maximumNumberOfReservedFragments = 64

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

private extension UnsafeRawBufferPointer {
    func readUInt16Le(offset: Int) -> UInt16 {
        UInt16(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    func readUInt32Le(offset: Int) -> UInt32 {
        UInt32(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    func readUInt64Le(offset: Int) -> UInt64 {
        UInt64(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }

    func slice(from offset: Int, to endOffset: Int? = nil) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(rebasing: self[offset ..< (endOffset ?? count)])
    }
}

private struct Message {
    let header: Data
    let payload: Data
}

private struct MessageAssembler {
    private let headerSize: Int
    private var messageId: UInt32 = 0
    private var numberOfFragments = 0
    private var nextFragment = 0
    private var header = Data()
    private var payload = Data()
    private var latestMessageIds: [UInt32] = []

    init(headerSize: Int) {
        self.headerSize = headerSize
    }

    mutating func append(messageId: UInt32,
                         numberOfFragments: Int,
                         fragment: Int,
                         bytes: UnsafeRawBufferPointer) -> Message?
    {
        guard !latestMessageIds.contains(messageId) else {
            return nil
        }
        if fragment == 0 {
            self.messageId = messageId
            self.numberOfFragments = numberOfFragments
            nextFragment = 0
            header = Data()
            payload = Data(capacity: min(numberOfFragments, maximumNumberOfReservedFragments) * bytes.count)
        } else if messageId != self.messageId || fragment != nextFragment {
            self.numberOfFragments = 0
            return nil
        }
        nextFragment += 1
        let headerCount = min(headerSize - header.count, bytes.count)
        header.append(bytes.slice(from: 0, to: headerCount).assumingMemoryBound(to: UInt8.self))
        payload.append(bytes.slice(from: headerCount).assumingMemoryBound(to: UInt8.self))
        guard self.numberOfFragments > 0, nextFragment == self.numberOfFragments else {
            return nil
        }
        self.numberOfFragments = 0
        latestMessageIds.append(messageId)
        if latestMessageIds.count > 8 {
            latestMessageIds.removeFirst()
        }
        guard header.count == headerSize else {
            return nil
        }
        let message = Message(header: header, payload: payload)
        payload = Data()
        return message
    }
}

class AccsoonSeeMoProtocol {
    weak var delegate: (any AccsoonSeeMoProtocolDelegate)?
    private var buffer = Data()
    private var connected = false
    private var latestProbeTime: ContinuousClock.Instant?
    private var video = MessageAssembler(headerSize: videoMessageHeaderSize)
    private var audio = MessageAssembler(headerSize: audioMessageHeaderSize)

    func handleData(data: Data, now: ContinuousClock.Instant) {
        if buffer.isEmpty {
            buffer = data
        } else {
            buffer.append(data)
        }
        let offset = buffer.withUnsafeBytes { bytes in
            handleUsbFrames(bytes: bytes, now: now)
        }
        if offset == buffer.count {
            buffer = Data()
        } else if offset > 0 {
            buffer = buffer.subdata(in: buffer.startIndex + offset ..< buffer.endIndex)
        }
    }

    func keepAlive() {
        guard connected else {
            return
        }
        sendConnect()
    }

    func disconnect() {
        guard connected else {
            return
        }
        connected = false
        sendCommand(command: .disconnect, payload: Data([0]))
    }

    private func handleUsbFrames(bytes: UnsafeRawBufferPointer, now: ContinuousClock.Instant) -> Int {
        var offset = 0
        while bytes.count - offset >= usbFrameHeaderSize {
            guard bytes.readUInt32Le(offset: offset) == usbFrameMagic else {
                offset += 1
                continue
            }
            let payloadOffset = offset + usbFrameHeaderSize
            let endOffset = payloadOffset + Int(bytes.readUInt16Le(offset: offset + 6))
            guard bytes.count >= endOffset else {
                break
            }
            if bytes[offset + 4] == usbFrameTypeRtms {
                handleRtmsFrame(frame: bytes.slice(from: payloadOffset, to: endOffset), now: now)
            }
            offset = endOffset
        }
        return offset
    }

    private func handleRtmsFrame(frame: UnsafeRawBufferPointer, now: ContinuousClock.Instant) {
        guard frame.count >= rtmsFrameHeaderSize, frame.readUInt32Le(offset: 0) == rtmsFrameMagic else {
            return
        }
        let body = frame.slice(from: rtmsFrameHeaderSize)
        switch frame[10] {
        case rtmsFrameTypeCommand:
            handleCommand(body: body, now: now)
        case rtmsFrameTypeMessage:
            handleMessage(body: body)
        default:
            break
        }
    }

    private func handleCommand(body: UnsafeRawBufferPointer, now: ContinuousClock.Instant) {
        guard body.count >= rtmsCommandHeaderSize else {
            return
        }
        switch RtmsCommand(rawValue: body.readUInt16Le(offset: 0)) {
        case .beacon:
            handleBeacon(now: now)
        case .profile:
            handleProfile()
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

    private func handleProfile() {
        guard !connected else {
            return
        }
        connected = true
        sendConnect()
    }

    private func handleMessage(body: UnsafeRawBufferPointer) {
        guard body.count >= rtmsMessageHeaderSize, body[8] == rtmsMessageChannel else {
            return
        }
        let messageId = body.readUInt32Le(offset: 0)
        let numberOfFragments = Int(body.readUInt16Le(offset: 4))
        let fragment = Int(body.readUInt16Le(offset: 6))
        let bytes = body.slice(from: rtmsMessageHeaderSize)
        switch body[9] {
        case rtmsMessageSubChannelVideo:
            if let message = video.append(messageId: messageId,
                                          numberOfFragments: numberOfFragments,
                                          fragment: fragment,
                                          bytes: bytes)
            {
                handleVideoMessage(message: message)
            }
        case rtmsMessageSubChannelAudio:
            if let message = audio.append(messageId: messageId,
                                          numberOfFragments: numberOfFragments,
                                          fragment: fragment,
                                          bytes: bytes)
            {
                handleAudioMessage(message: message)
            }
        default:
            break
        }
    }

    private func handleVideoMessage(message: Message) {
        let (timestamp, frameType, sequence, length) = message.header.withUnsafeBytes { header in
            (header.readUInt64Le(offset: 0),
             header.readUInt16Le(offset: 10),
             header.readUInt32Le(offset: 16),
             Int(header.readUInt32Le(offset: 20)))
        }
        delegate?.accsoonSeeMoProtocolVideo(frame: .init(
            timestamp: timestamp,
            sequence: sequence,
            isConfiguration: frameType == videoFrameTypeConfiguration,
            data: message.payload.prefix(length)
        ))
    }

    private func handleAudioMessage(message: Message) {
        let (timestamp, length) = message.header.withUnsafeBytes { header in
            (header.readUInt64Le(offset: 0), Int(header.readUInt32Le(offset: 18)))
        }
        delegate?.accsoonSeeMoProtocolAudio(frame: .init(timestamp: timestamp,
                                                         data: message.payload.prefix(length)))
    }

    private func sendConnect() {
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
