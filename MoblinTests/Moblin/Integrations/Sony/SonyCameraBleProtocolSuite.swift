import Foundation
@testable import Moblin
import Testing

private struct SettableFpsCase: CustomTestStringConvertible {
    let testDescription: String
    let fps: SettingsSonyCameraFps
    let choice: [UInt8]
    let value: UInt8?
}

private struct CustomDestinationCase: CustomTestStringConvertible {
    let testDescription: String
    let url: String
    let streamKey: String
    let destination: SonyCameraDestination?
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

    @Test(arguments: [("0101000000", true), ("0200000000", false), ("0000000000", false), ("", false)])
    func streamErrorFatal(hexString: String, expected: Bool) throws {
        let body = try Data(hexString: hexString)
        #expect(isSonyCameraStreamErrorFatal(body: body) == expected)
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
        (6_000_000, 6_000_000),
        (6_050_000, 6_000_000),
        (1_500_000, 4_500_000),
        (38_000_000, 27_000_000),
    ] as [(UInt32, UInt32)])
    func closestBitrate(bitrate: UInt32, expected: UInt32) throws {
        let supported = try SonyCameraBitrate(body: Data([0x00, 0x96, 0x01, 0x0E, 0x00, 0x2D]))
        #expect(supported.closest(bitrate: bitrate) == expected)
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
        CustomDestinationCase(
            testDescription: "RTMP",
            url: "rtmp://10.0.0.2:1936/live",
            streamKey: "key",
            destination: .init(url: "rtmp://10.0.0.2:1936/live", streamKey: "key")
        ),
        CustomDestinationCase(
            testDescription: "RTMPS",
            url: "rtmps://a.com/live2",
            streamKey: "key",
            destination: .init(url: "rtmps://a.com/live2", streamKey: "key")
        ),
        CustomDestinationCase(
            testDescription: "SRT",
            url: "srt://10.0.0.2:4000",
            streamKey: "",
            destination: .init(url: "srt://10.0.0.2", port: 4000, latency: 500, streamKey: "")
        ),
        CustomDestinationCase(
            testDescription: "SRT with stream id in URL",
            url: "srt://10.0.0.2:4000?streamid=1234",
            streamKey: "",
            destination: .init(url: "srt://10.0.0.2", port: 4000, latency: 500, streamKey: "1234")
        ),
        CustomDestinationCase(
            testDescription: "SRT with stream key",
            url: "srt://10.0.0.2:4000?streamid=1234",
            streamKey: "key",
            destination: .init(url: "srt://10.0.0.2", port: 4000, latency: 500, streamKey: "key")
        ),
        CustomDestinationCase(
            testDescription: "SRT without port",
            url: "srt://10.0.0.2",
            streamKey: "",
            destination: nil
        ),
        CustomDestinationCase(
            testDescription: "Too big SRT port",
            url: "srt://10.0.0.2:70000",
            streamKey: "",
            destination: nil
        ),
        CustomDestinationCase(
            testDescription: "Other",
            url: "https://a.com",
            streamKey: "",
            destination: nil
        ),
        CustomDestinationCase(testDescription: "No host", url: "rtmp://", streamKey: "", destination: nil),
        CustomDestinationCase(testDescription: "Empty", url: "", streamKey: "", destination: nil),
    ])
    private func customDestination(testCase: CustomDestinationCase) {
        #expect(SonyCameraDestination(customUrl: testCase.url, latency: 500, streamKey: testCase.streamKey)
            == testCase.destination)
    }

    @Test(arguments: [("020fa0ffff0000", 4000), ("010000ffff0000", nil)] as [(String, UInt16?)])
    func parsePort(hexString: String, expected: UInt16?) throws {
        #expect(try parseSonyCameraPort(body: Data(hexString: hexString)) == expected)
    }

    @Test(arguments: [(1000, 1000), (2000, 1000), (0, 20), (120, 120)] as [(UInt16, UInt16)])
    func closestLatency(latency: UInt16, expected: UInt16) throws {
        let cameraLatency = try SonyCameraLatency(body: Data(hexString: "00c803e80014"))
        #expect(cameraLatency.current == 200)
        #expect(cameraLatency.closest(latency: latency) == expected)
    }

    @Test(arguments: [("00020001", false), ("000200010003", true), ("0300", false), ("", false)])
    func wifiSettable(hexString: String, expected: Bool) throws {
        let functions = try Data(hexString: hexString)
        #expect(isSonyCameraWifiSettable(functions: functions) == expected)
    }

    @Test
    func packLatency() {
        #expect(packSonyCameraLatency(1000).hexString() == "03e8")
    }

    @Test
    func packPort() {
        #expect(packSonyCameraPort(4000).hexString() == "010fa0")
    }

    @Test(arguments: [
        ("0400000201", .init(isOn: false, ssid: nil)),
        ("0900000202046e756c6c", .init(isOn: true, ssid: nil)),
        ("090000020204486f6d65", .init(isOn: true, ssid: "Home")),
        ("080000020204486f6d", .init(isOn: true, ssid: nil)),
        ("0400", nil),
        ("", nil),
    ] as [(String, SonyCameraNetwork?)])
    func network(hexString: String, expected: SonyCameraNetwork?) throws {
        let data = try Data(hexString: hexString)
        #expect(SonyCameraNetwork(data: data) == expected)
    }
}
