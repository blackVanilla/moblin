import Foundation
@testable import Moblin
import Testing

private struct SettableFpsCase: CustomTestStringConvertible {
    let testDescription: String
    let fps: SettingsSonyCameraFps
    let choice: [UInt8]
    let value: UInt8?
}

private struct DestinationCase: CustomTestStringConvertible {
    let testDescription: String
    let url: String
    let port: UInt16
    let isMoblin: Bool
}

struct SonyCameraBleProtocolSuite {
    @Test
    func packGetFrame() {
        let frame = SonyCameraTunnelFrame(
            operation: .get,
            type: SonyCameraTunnelGetType.url.rawValue,
            sessionId: 1
        )
        #expect(frame.pack().hexString() == "0c000101010000000701000000")
    }

    @Test
    func packOpenFrame() {
        let frame = SonyCameraTunnelFrame(
            operation: .open,
            type: sonyCameraTunnelOpenType,
            sessionId: 2,
            body: sonyCameraTunnelClientName
        )
        #expect(frame.pack().hexString() == "114002010100000001020000004341417070")
    }

    @Test
    func unpackSetResponseFrame() throws {
        let data = try Data(hexString: "114001010100000011010000000000000000")
        #expect(try SonyCameraTunnelFrame(data: data) == .init(
            operation: .set,
            type: SonyCameraTunnelSetType.streamingMode.rawValue,
            sessionId: 1,
            body: Data(count: 5)
        ))
    }

    @Test
    func unpackStreamErrorNotificationFrame() throws {
        let data = try Data(hexString: "118001010100000004000000000101000000")
        #expect(try SonyCameraTunnelFrame(data: data) == .init(
            operation: .notification,
            type: sonyCameraTunnelStreamErrorType,
            sessionId: 0,
            body: Data([1, 1, 0, 0, 0])
        ))
    }

    @Test(arguments: [
        "",
        "0c0001",
        "0d000101010000000701000000",
        "0c123401010000000701000000",
        "0c000102010000000701000000",
    ])
    func unpackBadFrame(hexString: String) throws {
        let data = try Data(hexString: hexString)
        #expect(throws: (any Error).self) {
            try SonyCameraTunnelFrame(data: data)
        }
    }

    @Test
    func unpackBitrate() throws {
        let bitrate = try SonyCameraBitrate(body: Data([0x00, 0x96, 0x01, 0x0E, 0x00, 0x2D]))
        #expect(bitrate.current == 15_000_000)
        #expect(bitrate.maximum == 27_000_000)
        #expect(bitrate.minimum == 4_500_000)
    }

    @Test(arguments: [
        (6_000_000, "003c"),
        (1_500_000, "002d"),
        (38_000_000, "010e"),
    ] as [(UInt32, String)])
    func packBitrate(bitrate: UInt32, expected: String) throws {
        let supported = try SonyCameraBitrate(body: Data([0x00, 0x96, 0x01, 0x0E, 0x00, 0x2D]))
        #expect(supported.pack(bitrate: bitrate).hexString() == expected)
    }

    @Test(arguments: [
        SettableFpsCase(testDescription: "Low PAL", fps: .low, choice: [2, 0x0A], value: 4),
        SettableFpsCase(testDescription: "High PAL", fps: .high, choice: [4, 0x0A], value: 2),
        SettableFpsCase(testDescription: "Low NTSC", fps: .low, choice: [1, 0x05], value: 3),
        SettableFpsCase(testDescription: "High NTSC", fps: .high, choice: [3, 0x05], value: 1),
        SettableFpsCase(testDescription: "High at 4K", fps: .high, choice: [4, 0x08], value: 4),
        SettableFpsCase(testDescription: "None", fps: .high, choice: [0, 0x00], value: nil),
    ])
    private func settableFps(testCase: SettableFpsCase) throws {
        let choice = try SonyCameraChoice(body: Data(testCase.choice))
        #expect(testCase.fps.toSonyCamera(choice: choice) == testCase.value)
    }

    @Test
    func statusRead() throws {
        let data = try Data(hexString: """
        040001000003000200030003000500040000000300050103000600030007010300080003000901
        """)
        let status = SonyCameraStatus(data: data)
        #expect(status.streaming == true)
        #expect(status.recording == false)
        #expect(status.streamingMode == true)
    }

    @Test
    func statusNotificationHasOnlyChangedValues() {
        let status = SonyCameraStatus(data: Data([0x03, 0x00, 0x09, 0x01]))
        #expect(status.streaming == nil)
        #expect(status.recording == nil)
        #expect(status.streamingMode == true)
    }

    @Test(arguments: [[], [0x00], [0x03, 0x00], [0x09, 0x00, 0x07, 0x01]] as [[UInt8]])
    func statusBad(data: [UInt8]) {
        #expect(SonyCameraStatus(data: Data(data)).streaming == nil)
    }

    @Test(arguments: [
        ("12000002030001000500000000005c0000000001", nil),
        ("120000020300010005000000005c0000000001", 92),
        ("12000002030001000500000000ff0000000001", nil),
        ("", nil),
    ] as [(String, Int?)])
    func batteryPercentage(hexString: String, expected: Int?) throws {
        let data = try Data(hexString: hexString)
        #expect(parseSonyCameraBatteryPercentage(data: data) == expected)
    }

    @Test(arguments: [
        ("0700000100000001", nil),
        ("0700000200000001", true),
        ("0700000200000002", false),
        ("07000002", nil),
    ] as [(String, Bool?)])
    func pairingResult(hexString: String, expected: Bool?) throws {
        let data = try Data(hexString: hexString)
        #expect(parseSonyCameraPairingResult(data: data) == expected)
    }

    @Test(arguments: [
        ([0x2D, 0x01, 0x03, 0x00, 0x65], true),
        ([0x2D, 0x01, 0x02, 0x00, 0x65], false),
        ([0x2D, 0x01], false),
    ] as [([UInt8], Bool)])
    func manufacturerData(data: [UInt8], expected: Bool) {
        #expect(isSonyCamera(manufacturerData: Data(data)) == expected)
    }

    @Test(arguments: [
        DestinationCase(
            testDescription: "Hotspot",
            url: "rtmp://172.20.10.1/live",
            port: 1935,
            isMoblin: true
        ),
        DestinationCase(
            testDescription: "Port",
            url: "rtmp://10.0.0.2:1936/live",
            port: 1936,
            isMoblin: true
        ),
        DestinationCase(
            testDescription: "Other port",
            url: "rtmp://10.0.0.2/live",
            port: 1936,
            isMoblin: false
        ),
        DestinationCase(
            testDescription: "Other host",
            url: "rtmp://10.0.0.3/live",
            port: 1935,
            isMoblin: false
        ),
        DestinationCase(
            testDescription: "Other app",
            url: "rtmp://10.0.0.2/app",
            port: 1935,
            isMoblin: false
        ),
        DestinationCase(testDescription: "SRT", url: "srt://10.0.0.2:1935/live", port: 1935, isMoblin: false),
        DestinationCase(testDescription: "Empty", url: "", port: 1935, isMoblin: false),
    ])
    private func destination(testCase: DestinationCase) {
        #expect(isSonyCameraStreamingToMoblin(
            url: testCase.url,
            addresses: ["10.0.0.2", "172.20.10.1"],
            port: testCase.port
        ) == testCase.isMoblin)
    }
}
