import SwiftUI

private struct DeviceView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        Toggle(isOn: Binding(get: {
            device.isStarted
        }, set: { value in
            if value {
                model.startSonyCameraLiveStream(device: device)
            } else {
                model.stopSonyCameraLiveStream(device: device)
            }
        })) {
            HStack {
                Text(device.name)
                Spacer()
                GrayTextView(text: formatSonyCameraState(device.state))
            }
        }
        .disabled(!device.canStartLive())
    }
}

struct QuickButtonSonyCamerasView: View {
    let model: Model
    @ObservedObject var sonyCameras: SettingsSonyCameras

    var body: some View {
        Form {
            Section {
                List {
                    ForEach(sonyCameras.devices) {
                        DeviceView(model: model, device: $0)
                    }
                }
            }
            SonyCameraUsbControlView(model: model, usb: model.sonyCameraUsbProvider)
            ShortcutSectionView {
                NavigationLink {
                    SonyCamerasSettingsView(model: model, sonyCameras: sonyCameras)
                } label: {
                    Label("Sony cameras", systemImage: "camera")
                }
            }
        }
        .navigationTitle("Sony cameras")
    }
}
