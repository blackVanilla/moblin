import Foundation
@testable import Moblin
import Testing

struct SettingsAccsoonSeeMoSuite {
    @Test
    func firstDeviceGetsTheFirstDeviceId() {
        let accsoonSeeMo = SettingsAccsoonSeeMo()
        let device = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000457")
        #expect(device.id == accsoonSeeMoFirstDeviceId)
        #expect(device.name == "HDMI")
        #expect(device.serialNumber == "185000457")
    }

    @Test
    func sameSerialNumberReturnsTheSameDevice() {
        let accsoonSeeMo = SettingsAccsoonSeeMo()
        let first = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000457")
        let second = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000457")
        #expect(first === second)
        #expect(accsoonSeeMo.devices.count == 1)
    }

    @Test
    func otherSerialNumberCreatesAnotherDevice() {
        let accsoonSeeMo = SettingsAccsoonSeeMo()
        let first = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000457")
        let second = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000999")
        #expect(first.id != second.id)
        #expect(second.id != accsoonSeeMoFirstDeviceId)
        #expect(accsoonSeeMo.devices.map(\.name) == ["HDMI", "HDMI 1"])
        #expect(accsoonSeeMo.devices.map(\.serialNumber) == ["185000457", "185000999"])
    }

    @Test
    func devicesSurviveEncodeAndDecode() throws {
        let accsoonSeeMo = SettingsAccsoonSeeMo()
        let device = accsoonSeeMo.getOrCreateDevice(serialNumber: "185000999")
        device.name = "Camera"
        device.latency = 250
        let decoded = try JSONDecoder().decode(SettingsAccsoonSeeMo.self,
                                               from: JSONEncoder().encode(accsoonSeeMo))
        #expect(decoded.devices.map(\.id) == [device.id])
        #expect(decoded.devices.map(\.name) == ["Camera"])
        #expect(decoded.devices.map(\.serialNumber) == ["185000999"])
        #expect(decoded.devices.map(\.latency) == [250])
    }

    @Test
    func oldSettingsWithoutDevicesDecodeToNoDevices() throws {
        let json = #"{"enabled":false,"latency":100}"#
        let decoded = try JSONDecoder().decode(SettingsAccsoonSeeMo.self, from: Data(json.utf8))
        #expect(decoded.devices.isEmpty)
    }

    @Test
    func videoSourceWithoutCameraIdUsesTheFirstDevice() throws {
        let json = #"{"cameraPosition":"Accsoon SeeMo"}"#
        let widget = try JSONDecoder().decode(SettingsWidgetVideoSource.self, from: Data(json.utf8))
        #expect(widget.videoSource.cameraPosition == .accsoonSeeMo)
        #expect(widget.videoSource.accsoonSeeMoCameraId == accsoonSeeMoFirstDeviceId)
    }

    @Test
    func videoSourceCameraIdSurvivesEncodeAndDecode() throws {
        let cameraId = UUID()
        let widget = SettingsWidgetVideoSource()
        widget.videoSource.updateCameraId(settingsCameraId: .accsoonSeeMo(id: cameraId))
        let decoded = try JSONDecoder().decode(SettingsWidgetVideoSource.self,
                                               from: JSONEncoder().encode(widget))
        #expect(decoded.videoSource.cameraPosition == .accsoonSeeMo)
        #expect(decoded.videoSource.accsoonSeeMoCameraId == cameraId)
    }

    @Test
    func micOfTheFirstDeviceIsRecognizedByInputUid() {
        let mic = SettingsMicsMic(name: "Accsoon SeeMo",
                                  inputUid: accsoonSeeMoFirstDeviceId.uuidString,
                                  connected: false)
        #expect(mic.isAccsoonSeeMo())
        #expect(!mic.isExternal())
    }

    @Test
    func micIsRecognizedByCameraName() {
        let device = SettingsAccsoonSeeMoDevice()
        let mic = SettingsMicsMic(name: device.camera(), inputUid: device.id.uuidString, connected: false)
        #expect(mic.isAccsoonSeeMo())
        #expect(!mic.isExternal())
    }
}
