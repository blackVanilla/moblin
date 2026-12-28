import SwiftUI

private func formatSonyCameraUsbState(_ state: SonyCameraUsbState) -> String {
    switch state {
    case .idle:
        String(localized: "Not started")
    case .searching:
        String(localized: "No camera connected")
    case .notSupported:
        String(localized: "Not supported")
    case .notAuthorized:
        String(localized: "Not authorized")
    case .connecting:
        String(localized: "Connecting")
    case .connected:
        String(localized: "Connected")
    case .failed:
        String(localized: "Failed")
    }
}

extension SonyCameraPropertyCode {
    func toString() -> String {
        switch self {
        case .whiteBalance:
            String(localized: "White balance")
        case .aperture:
            String(localized: "Aperture")
        case .focusMode:
            String(localized: "Focus mode")
        case .exposureMode:
            String(localized: "Exposure mode")
        case .exposureCompensation:
            String(localized: "Exposure compensation")
        case .firmwareVersion:
            String(localized: "Firmware version")
        case .lens:
            String(localized: "Lens")
        case .streamStatus:
            String(localized: "Stream")
        case .shutterSpeed:
            String(localized: "Shutter speed")
        case .colorTemperature:
            String(localized: "Color temperature")
        case .battery:
            String(localized: "Battery")
        case .recordingState:
            String(localized: "Recording")
        case .iso:
            String(localized: "ISO")
        case .remainingRecordingTime, .remainingRecordingTimeSlot2:
            String(localized: "Remaining recording time")
        }
    }
}

private struct PropertyView: View {
    let model: Model
    let code: SonyCameraPropertyCode
    let property: SonyCameraProperty

    private func values() -> [SonyCameraValue] {
        let values = property.settableValues()
        return values.contains(property.value) ? values : [property.value] + values
    }

    var body: some View {
        Picker(code.toString(), selection: Binding(get: {
            property.value
        }, set: {
            model.sonyCameraUsb.set(property: property, value: $0)
        })) {
            ForEach(values(), id: \.self) {
                Text(formatSonyCameraValue(code: code, value: $0))
            }
        }
        .disabled(!property.canSet())
    }
}

private struct InformationView: View {
    let properties: SonyCameraProperties

    var body: some View {
        Section {
            if let lens = properties.text(.lens) {
                TextItemView(name: SonyCameraPropertyCode.lens.toString(), value: lens)
            }
            if let percentage = properties.batteryPercentage() {
                TextItemView(name: SonyCameraPropertyCode.battery.toString(), value: "\(percentage)%")
            }
            if let seconds = properties.remainingRecordingTime() {
                TextItemView(
                    name: SonyCameraPropertyCode.remainingRecordingTime.toString(),
                    value: Duration.seconds(seconds).formatted()
                )
            }
            if let version = properties.text(.firmwareVersion) {
                TextItemView(name: SonyCameraPropertyCode.firmwareVersion.toString(), value: version)
            }
        } header: {
            Text("Camera")
        }
    }
}

struct SonyCameraUsbControlView: View {
    let model: Model
    @ObservedObject var usb: SonyCameraUsbProvider

    var body: some View {
        if usb.state == .connected {
            Section {
                ForEach(sonyCameraAdjustableProperties, id: \.self) { code in
                    if let property = usb.properties.get(code) {
                        PropertyView(model: model, code: code, property: property)
                    }
                }
            } header: {
                Text("Control")
            } footer: {
                Text("Settings the camera does not allow to change right now are disabled.")
            }
            Section {
                TextButtonView(usb.properties.isRecording() ? "Stop recording" : "Start recording") {
                    model.sonyCameraUsb.toggleRecording()
                }
            }
        }
    }
}

struct SonyCameraUsbSettingsView: View {
    let model: Model
    @ObservedObject var sonyCameras: SettingsSonyCameras
    @ObservedObject var usb: SonyCameraUsbProvider

    var body: some View {
        Form {
            Section {
                Toggle("Enabled", isOn: $sonyCameras.usbEnabled)
                    .onChange(of: sonyCameras.usbEnabled) { _ in
                        model.reloadSonyCameraUsb()
                    }
                Toggle("Video", isOn: $sonyCameras.usbVideo)
                    .onChange(of: sonyCameras.usbVideo) { _ in
                        model.reloadSonyCameraUsb()
                    }
                TextItemLocalizedView(name: "Status", value: formatSonyCameraUsbState(usb.state))
            } footer: {
                Text("""
                Connect the camera with a USB cable, enable PC Remote in its network menu and select \
                Remote Shooting as USB connection mode. Video is the camera's live view, with low \
                resolution and no audio. Select it as video source in a scene.
                """)
            }
            if usb.state == .connected {
                InformationView(properties: usb.properties)
            }
            SonyCameraUsbControlView(model: model, usb: usb)
        }
        .navigationTitle("USB control")
    }
}
