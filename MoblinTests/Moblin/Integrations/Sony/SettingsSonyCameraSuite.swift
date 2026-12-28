import Foundation
@testable import Moblin
import Testing

struct SettingsSonyCameraSuite {
    private let destination = SonyCameraDestination(url: "rtmp://10.0.0.2/live", streamKey: "key")

    @Test
    func encodeAndDecode() throws {
        let device = SettingsSonyCamera()
        device.name = "ZV-E10 II"
        device.bluetoothPeripheralName = "ZV-E10M2"
        device.bluetoothPeripheralId = UUID()
        device.resolution = .r2160p
        device.fps = .high
        device.bitrate = 20_000_000
        device.autoRestartStream = true
        device.turnOffStreamingMode = false
        device.isStarted = true
        device.url = "rtmp://172.20.10.1/live"
        device.urlType = .custom
        device.serverProtocol = .srt
        device.serverAddress = "172.20.10.1"
        device.customUrl = "srt://10.0.0.2:4000"
        device.customStreamKey = "1234"
        device.srtLatency = 500
        device.writtenStreamKey = "5678"
        let decoded = try JSONDecoder().decode(
            SettingsSonyCamera.self,
            from: JSONEncoder().encode(device)
        )
        #expect(decoded.id == device.id)
        #expect(decoded.name == device.name)
        #expect(decoded.bluetoothPeripheralName == device.bluetoothPeripheralName)
        #expect(decoded.bluetoothPeripheralId == device.bluetoothPeripheralId)
        #expect(decoded.serverRtmpStreamId == device.serverRtmpStreamId)
        #expect(decoded.serverSrtStreamId == device.serverSrtStreamId)
        #expect(decoded.urlType == .custom)
        #expect(decoded.serverProtocol == .srt)
        #expect(decoded.serverAddress == "172.20.10.1")
        #expect(decoded.customUrl == "srt://10.0.0.2:4000")
        #expect(decoded.customStreamKey == "1234")
        #expect(decoded.srtLatency == 500)
        #expect(decoded.isSrt())
        #expect(decoded.streamSettings(destination: destination) == SonyCameraStreamSettings(
            resolution: .r2160p,
            fps: .high,
            bitrate: 20_000_000,
            destination: destination,
            writtenStreamKey: "5678",
            turnOffStreamingMode: false
        ))
        #expect(decoded.autoRestartStream)
        #expect(decoded.isStarted)
        #expect(decoded.url == device.url)
    }

    @Test
    func decodeUnknownValuesAsDefaults() throws {
        let decoded = try JSONDecoder().decode(
            SettingsSonyCamera.self,
            from: Data(#"{"resolution": "8K", "fps": "Highest", "serverProtocol": "WHIP"}"#.utf8)
        )
        #expect(decoded.streamSettings(destination: destination) == SonyCameraStreamSettings(
            destination: destination
        ))
        #expect(decoded.serverProtocol == .rtmp)
        #expect(decoded.srtLatency == 1000)
        #expect(!decoded.isSrt())
        #expect(decoded.urlType == .server)
        #expect(!decoded.canStartLive())
    }

    @Test(arguments: [(.server, "", true), (.custom, "", false), (.custom, "rtmp://10.0.0.2/live", true)]
        as [(SettingsDjiDeviceUrlType, String, Bool)])
    func canStartLive(urlType: SettingsDjiDeviceUrlType, customUrl: String, expected: Bool) {
        let device = SettingsSonyCamera()
        device.bluetoothPeripheralId = UUID()
        device.urlType = urlType
        device.customUrl = customUrl
        #expect(device.canStartLive() == expected)
    }

    @Test(arguments: [(.server, .rtmp, true), (.server, .srt, false), (.custom, .rtmp, false)]
        as [(SettingsDjiDeviceUrlType, SettingsSonyCameraProtocol, Bool)])
    func isStreamingToRtmpServerStream(
        urlType: SettingsDjiDeviceUrlType,
        serverProtocol: SettingsSonyCameraProtocol,
        expected: Bool
    ) {
        let device = SettingsSonyCamera()
        device.urlType = urlType
        device.serverProtocol = serverProtocol
        #expect(device.isStreamingTo(rtmpServerStreamId: device.serverRtmpStreamId) == expected)
        #expect(!device.isStreamingTo(rtmpServerStreamId: UUID()))
    }

    @Test
    func encodeAndDecodeCameras() throws {
        let cameras = SettingsSonyCameras()
        cameras.devices = [SettingsSonyCamera()]
        cameras.usbEnabled = true
        cameras.usbVideo = false
        let decoded = try JSONDecoder().decode(
            SettingsSonyCameras.self,
            from: JSONEncoder().encode(cameras)
        )
        #expect(decoded.devices.map(\.id) == cameras.devices.map(\.id))
        #expect(decoded.usbEnabled)
        #expect(!decoded.usbVideo)
    }

    @Test
    func videoSourceSonyUsb() throws {
        let scene = SettingsScene(name: "Sony")
        scene.videoSource.updateCameraId(settingsCameraId: .sonyUsb)
        let decoded = try JSONDecoder().decode(SettingsScene.self, from: JSONEncoder().encode(scene))
        #expect(decoded.videoSource.cameraPosition == .sonyUsb)
        #expect(decoded.videoSource.getBufferedCameraId() == sonyUsbCameraId)
        #expect(decoded.videoSource.isNetwork(cameraId: sonyUsbCameraId))
    }
}
