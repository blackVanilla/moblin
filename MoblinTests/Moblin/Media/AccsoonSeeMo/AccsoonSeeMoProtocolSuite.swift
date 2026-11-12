import Foundation
@testable import Moblin
import Testing

private class Recorder: AccsoonSeeMoProtocolDelegate {
    var sent: [Data] = []
    var videoFrames: [AccsoonSeeMoVideoFrame] = []
    var audioFrames: [AccsoonSeeMoAudioFrame] = []

    func accsoonSeeMoProtocolSend(data: Data) {
        sent.append(data)
    }

    func accsoonSeeMoProtocolVideo(frame: AccsoonSeeMoVideoFrame) {
        videoFrames.append(frame)
    }

    func accsoonSeeMoProtocolAudio(frame: AccsoonSeeMoAudioFrame) {
        audioFrames.append(frame)
    }
}

private let deviceUid = Data([0x09, 0xE2, 0x06, 0x0B])
private let probe = Data([
    0xC6, 0xEA, 0x85, 0x78, 0x02, 0x00, 0x0E, 0x00,
    0x93, 0x6E, 0x77, 0x78, 0x6C, 0x62, 0x6F, 0x4D, 0x01, 0xFF, 0x00, 0x00, 0x17, 0x00,
])
private let connect = Data([
    0xC6, 0xEA, 0x85, 0x78, 0x02, 0x00, 0x0F, 0x00,
    0x93, 0x6E, 0x77, 0x78, 0x6C, 0x62, 0x6F, 0x4D, 0x01, 0xFF, 0x00, 0x00, 0x14, 0x00, 0x01,
])
private let disconnect = Data([
    0xC6, 0xEA, 0x85, 0x78, 0x02, 0x00, 0x0F, 0x00,
    0x93, 0x6E, 0x77, 0x78, 0x6C, 0x62, 0x6F, 0x4D, 0x01, 0xFF, 0x00, 0x00, 0x16, 0x00, 0x00,
])

private func makeUsbFrame(_ rtmsFrame: Data) -> Data {
    let writer = ByteWriter()
    writer.writeBytes(Data([0xC6, 0xEA, 0x85, 0x78, 0x02, 0x00]))
    writer.writeUInt16Le(UInt16(rtmsFrame.count))
    writer.writeBytes(rtmsFrame)
    return writer.data
}

private func makeCommand(_ command: UInt16, _ payload: Data = Data()) -> Data {
    let writer = ByteWriter()
    writer.writeBytes(Data([0x93, 0x6E, 0x77, 0x78]))
    writer.writeBytes(deviceUid)
    writer.writeBytes(Data([0x01, 0xFF, 0x00, 0x00]))
    writer.writeUInt16Le(command)
    writer.writeBytes(payload)
    return makeUsbFrame(writer.data)
}

private func makeFragment(messageId: UInt32,
                          numberOfFragments: UInt16,
                          fragment: UInt16,
                          subChannel: UInt8,
                          payload: Data) -> Data
{
    let writer = ByteWriter()
    writer.writeBytes(Data([0x93, 0x6E, 0x77, 0x78]))
    writer.writeBytes(deviceUid)
    writer.writeBytes(Data([0x01, 0x00, 0x01, 0x00]))
    writer.writeUInt32Le(messageId)
    writer.writeUInt16Le(numberOfFragments)
    writer.writeUInt16Le(fragment)
    writer.writeBytes(Data([0x00, subChannel, 0x00, 0x00]))
    writer.writeBytes(payload)
    return makeUsbFrame(writer.data)
}

private func makeVideoMessage(timestamp: UInt32, frameType: UInt16, sequence: UInt32, data: Data) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(timestamp)
    writer.writeUInt32Le(0)
    writer.writeUInt16Le(0x60)
    writer.writeUInt16Le(frameType)
    writer.writeBytes(Data([0x1F, 0x1F, 0x00, 0x00]))
    writer.writeUInt32Le(sequence)
    writer.writeUInt32Le(UInt32(data.count))
    writer.writeBytes(data)
    return writer.data
}

private func makeAudioMessage(timestamp: UInt32, data: Data) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(timestamp)
    writer.writeUInt32Le(0)
    writer.writeBytes(Data([0x25, 0x00, 0x80, 0xBB, 0x50, 0x00]))
    writer.writeUInt32Le(7)
    writer.writeUInt32Le(UInt32(data.count))
    writer.writeBytes(data)
    return writer.data
}

private func makeConnected(recorder: Recorder, now: ContinuousClock.Instant) -> AccsoonSeeMoProtocol {
    let seeMoProtocol = AccsoonSeeMoProtocol()
    seeMoProtocol.delegate = recorder
    seeMoProtocol.handleData(data: makeCommand(0x18, Data("{}".utf8)), now: now)
    recorder.sent.removeAll()
    return seeMoProtocol
}

struct AccsoonSeeMoProtocolSuite {
    @Test
    func beaconSendsProbe() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        seeMoProtocol.handleData(data: makeCommand(0x28), now: .now)
        #expect(recorder.sent == [probe])
    }

    @Test
    func beaconsSendOneProbePerHalfSecond() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let now = ContinuousClock.now
        seeMoProtocol.handleData(data: makeCommand(0x28), now: now)
        seeMoProtocol.handleData(data: makeCommand(0x28), now: now + .milliseconds(300))
        seeMoProtocol.handleData(data: makeCommand(0x28), now: now + .milliseconds(600))
        #expect(recorder.sent == [probe, probe])
    }

    @Test
    func profileSendsConnect() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        seeMoProtocol.handleData(data: makeCommand(0x18, Data("{}".utf8)), now: .now)
        #expect(recorder.sent == [connect])
    }

    @Test
    func beaconAfterProfileSendsNothing() {
        let recorder = Recorder()
        let now = ContinuousClock.now
        let seeMoProtocol = makeConnected(recorder: recorder, now: now)
        seeMoProtocol.handleData(data: makeCommand(0x28), now: now + .seconds(5))
        #expect(recorder.sent.isEmpty)
    }

    @Test
    func periodicSendsConnectAfterOneSecond() {
        let recorder = Recorder()
        let now = ContinuousClock.now
        let seeMoProtocol = makeConnected(recorder: recorder, now: now)
        seeMoProtocol.periodic(now: now + .milliseconds(900))
        seeMoProtocol.periodic(now: now + .milliseconds(1000))
        seeMoProtocol.periodic(now: now + .milliseconds(1100))
        #expect(recorder.sent == [connect])
    }

    @Test
    func periodicSendsNothingBeforeProfile() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        seeMoProtocol.periodic(now: .now + .seconds(5))
        #expect(recorder.sent.isEmpty)
    }

    @Test
    func disconnectSendsDisconnectOnce() {
        let recorder = Recorder()
        let seeMoProtocol = makeConnected(recorder: recorder, now: .now)
        seeMoProtocol.disconnect()
        seeMoProtocol.disconnect()
        #expect(recorder.sent == [disconnect])
    }

    @Test
    func videoMessageIsAssembledFromFragmentsSplitAcrossReads() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let data = Data((0 ..< 70000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let message = makeVideoMessage(timestamp: 1_342_431_199, frameType: 5, sequence: 66382, data: data)
        let stream = makeFragment(messageId: 500,
                                  numberOfFragments: 3,
                                  fragment: 0,
                                  subChannel: 0,
                                  payload: message.subdata(in: 0 ..< 32724))
            + makeFragment(messageId: 500,
                           numberOfFragments: 3,
                           fragment: 1,
                           subChannel: 0,
                           payload: message.subdata(in: 32724 ..< 65448))
            + makeFragment(messageId: 500,
                           numberOfFragments: 3,
                           fragment: 2,
                           subChannel: 0,
                           payload: message.subdata(in: 65448 ..< message.count))
        seeMoProtocol.handleData(data: stream.subdata(in: 0 ..< 40000), now: .now)
        seeMoProtocol.handleData(data: stream.subdata(in: 40000 ..< stream.count), now: .now)
        #expect(recorder.videoFrames.map(\.data) == [data])
        #expect(recorder.videoFrames.map(\.timestamp) == [1_342_431_199])
        #expect(recorder.videoFrames.map(\.sequence) == [66382])
        #expect(recorder.videoFrames.map(\.isConfiguration) == [false])
    }

    @Test
    func videoConfigurationMessageIsMarked() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let message = makeVideoMessage(timestamp: 1, frameType: 0xFF64, sequence: 2, data: Data([1, 2, 3]))
        seeMoProtocol.handleData(data: makeFragment(messageId: 1,
                                                    numberOfFragments: 1,
                                                    fragment: 0,
                                                    subChannel: 0,
                                                    payload: message),
                                 now: .now)
        #expect(recorder.videoFrames.map(\.isConfiguration) == [true])
    }

    @Test
    func repeatedMessageIsDropped() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let message = makeVideoMessage(timestamp: 1, frameType: 1, sequence: 2, data: Data([1, 2, 3]))
        let fragment = makeFragment(messageId: 9,
                                    numberOfFragments: 1,
                                    fragment: 0,
                                    subChannel: 0,
                                    payload: message)
        seeMoProtocol.handleData(data: fragment + fragment, now: .now)
        #expect(recorder.videoFrames.count == 1)
    }

    @Test
    func messageWithMissingFragmentIsDropped() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let message = makeVideoMessage(timestamp: 1, frameType: 1, sequence: 2, data: Data(count: 100))
        let stream = makeFragment(messageId: 9,
                                  numberOfFragments: 3,
                                  fragment: 0,
                                  subChannel: 0,
                                  payload: message.subdata(in: 0 ..< 40))
            + makeFragment(messageId: 9,
                           numberOfFragments: 3,
                           fragment: 2,
                           subChannel: 0,
                           payload: message.subdata(in: 80 ..< message.count))
        seeMoProtocol.handleData(data: stream, now: .now)
        #expect(recorder.videoFrames.isEmpty)
    }

    @Test
    func audioMessage() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        let data = Data([0xFF, 0xF1, 0x4C, 0x80, 0x01, 0x3F, 0xFC, 0x21, 0x1C])
        seeMoProtocol.handleData(data: makeFragment(messageId: 62147,
                                                    numberOfFragments: 1,
                                                    fragment: 0,
                                                    subChannel: 1,
                                                    payload: makeAudioMessage(timestamp: 77, data: data)),
                                 now: .now)
        #expect(recorder.audioFrames.map(\.data) == [data])
        #expect(recorder.audioFrames.map(\.timestamp) == [77])
    }

    @Test
    func garbageBeforeFrameIsSkipped() {
        let recorder = Recorder()
        let seeMoProtocol = AccsoonSeeMoProtocol()
        seeMoProtocol.delegate = recorder
        seeMoProtocol.handleData(data: Data([0x01, 0x02, 0xC6, 0xEA]) + makeCommand(0x28), now: .now)
        #expect(recorder.sent == [probe])
    }
}
