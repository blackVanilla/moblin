import Foundation
@testable import Moblin
import Testing

struct SettingsSonyCameraSuite {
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
        device.isStarted = true
        device.url = "rtmp://172.20.10.1/live"
        let decoded = try JSONDecoder().decode(
            SettingsSonyCamera.self,
            from: JSONEncoder().encode(device)
        )
        #expect(decoded.id == device.id)
        #expect(decoded.name == device.name)
        #expect(decoded.bluetoothPeripheralName == device.bluetoothPeripheralName)
        #expect(decoded.bluetoothPeripheralId == device.bluetoothPeripheralId)
        #expect(decoded.serverRtmpStreamId == device.serverRtmpStreamId)
        #expect(decoded.streamSettings() == device.streamSettings())
        #expect(decoded.autoRestartStream)
        #expect(decoded.isStarted)
        #expect(decoded.url == device.url)
    }

    @Test
    func decodeUnknownValuesAsDefaults() throws {
        let decoded = try JSONDecoder().decode(
            SettingsSonyCamera.self,
            from: Data(#"{"resolution": "8K", "fps": "Highest"}"#.utf8)
        )
        #expect(decoded.streamSettings() == SonyCameraStreamSettings())
        #expect(!decoded.canStartLive())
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
