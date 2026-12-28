import SwiftUI

func formatSonyCameraState(_ state: SonyCameraDeviceState?) -> String {
    switch state {
    case nil, .idle:
        String(localized: "Not started")
    case .connecting:
        String(localized: "Connecting")
    case .pairing:
        String(localized: "Pairing")
    case .pairingFailed:
        String(localized: "Pairing failed")
    case .configuring:
        String(localized: "Configuring")
    case .startingStream:
        String(localized: "Starting stream")
    case .streaming:
        String(localized: "Streaming")
    case .stoppingStream:
        String(localized: "Stopping stream")
    case .failed:
        String(localized: "Failed")
    }
}

private struct SonyCameraScannerSettingsView: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var scanner: SonyCameraScanner = .shared
    @Environment(\.dismiss) private var dismiss
    let onSelect: (SonyCameraDiscoveredDevice) -> Void

    var body: some View {
        Form {
            Section {
                if !model.bluetoothAllowed {
                    Text(bluetoothNotAllowedMessage)
                } else if scanner.discoveredDevices.isEmpty {
                    HCenter {
                        ProgressView()
                    }
                } else {
                    ForEach(scanner.discoveredDevices, id: \.peripheral.identifier) { discoveredDevice in
                        Button(discoveredDevice.name) {
                            onSelect(discoveredDevice)
                            dismiss()
                        }
                    }
                }
            } footer: {
                Text("Turn on Bluetooth on the camera and open its Bluetooth pairing screen.")
            }
        }
        .onAppear {
            scanner.startScanningForDevices()
        }
        .onDisappear {
            scanner.stopScanningForDevices()
        }
        .navigationTitle("Device")
    }
}

struct SonyCameraSelectDeviceSettingsView: View {
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        Section {
            NavigationLink {
                SonyCameraScannerSettingsView { discoveredDevice in
                    device.bluetoothPeripheralId = discoveredDevice.peripheral.identifier
                    device.bluetoothPeripheralName = discoveredDevice.name
                    device.url = ""
                }
            } label: {
                GrayTextView(text: device.bluetoothPeripheralName ?? String(localized: "Select device"))
            }
            .disabled(device.isStarted)
        } header: {
            Text("Device")
        }
    }
}

private struct SonyCameraConnectionSettingsView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera
    @ObservedObject var status: StatusOther

    var body: some View {
        Section {
            if !device.url.isEmpty {
                TextItemLocalizedView(name: "URL", value: device.url)
                if !model.isSonyCameraStreamingToThisDevice(device: device) {
                    Text("⚠️ The camera streams to another destination than Moblin's RTMP server.")
                }
            }
            if let batteryPercentage = device.batteryPercentage {
                TextItemLocalizedView(name: "Battery", value: "\(batteryPercentage)%")
            }
            TextButtonView("Read from camera") {
                model.readSonyCameraUrl(device: device)
            }
            .disabled(!device.canStartLive() || device.isStarted || device.state?.isBusy() == true)
        } header: {
            Text("Camera")
        } footer: {
            Text("Open the Bluetooth pairing screen on the camera the first time Moblin connects to it.")
        }
    }
}

private struct SonyCameraRtmpSettingsView: View {
    @EnvironmentObject var model: Model
    @ObservedObject var device: SettingsSonyCamera
    @ObservedObject var status: StatusOther
    @ObservedObject var rtmpServer: SettingsRtmpServer

    private func formatUrl(address: String) -> String {
        "rtmp://\(address):\(rtmpServer.port)\(rtmpServerApp)"
    }

    var body: some View {
        Section {
            if rtmpServer.streams.isEmpty {
                Text("No RTMP server streams exists")
            } else {
                Picker("Stream", selection: $device.serverRtmpStreamId) {
                    ForEach(rtmpServer.streams) { stream in
                        Text(stream.name)
                            .tag(stream.id)
                    }
                }
                .disabled(device.isStarted)
                UrlsView(status: status, showIPv6: false) {
                    formatUrl(address: $0)
                }
                if let stream = model.getRtmpStream(id: device.serverRtmpStreamId) {
                    HStack {
                        Text("Stream key")
                        Spacer()
                        GrayTextView(text: stream.streamKey)
                        CopyToClipboardButtonView(text: stream.streamKey)
                    }
                }
                if !rtmpServer.enabled {
                    Text("⚠️ The RTMP server is not enabled")
                }
            }
        } header: {
            Text("RTMP")
        } footer: {
            Text("""
            Moblin cannot change the URL and stream key in the camera. Enter them once in Sony's \
            Creators' App, and connect the camera to the same WiFi as this device.
            """)
        }
        .onAppear {
            if let stream = rtmpServer.streams.first,
               !rtmpServer.streams.contains(where: { $0.id == device.serverRtmpStreamId })
            {
                device.serverRtmpStreamId = stream.id
            }
        }
        ShortcutSectionView {
            RtmpServerSettingsView(rtmpServer: rtmpServer)
        }
    }
}

private struct SonyCameraStreamSettingsView: View {
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        Section {
            Picker("Resolution", selection: $device.resolution) {
                ForEach(SettingsSonyCameraResolution.allCases, id: \.self) {
                    Text($0.rawValue)
                }
            }
            .disabled(device.isStarted)
            Picker("FPS", selection: $device.fps) {
                ForEach(SettingsSonyCameraFps.allCases, id: \.self) {
                    Text($0.toString())
                }
            }
            .disabled(device.isStarted)
            Picker("Bitrate", selection: $device.bitrate) {
                ForEach(sonyCameraBitrates, id: \.self) {
                    Text(formatBytesPerSecond(speed: Int64($0)))
                }
            }
            .disabled(device.isStarted)
            Toggle("Auto-restart live stream when broken", isOn: $device.autoRestartStream)
        } header: {
            Text("Settings")
        } footer: {
            Text("""
            The camera's PAL/NTSC setting selects between 25 and 30 or 50 and 60 FPS. The closest \
            supported FPS and bitrate are used if the camera does not support the selected ones.
            """)
        }
    }
}

private struct SonyCameraStartStopButtonSettingsView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        if !device.isStarted {
            Section {
                TextButtonView("Start live stream") {
                    model.startSonyCameraLiveStream(device: device)
                }
            }
            .disabled(!device.canStartLive())
        } else {
            Section {
                TextButtonView("Stop live stream") {
                    model.stopSonyCameraLiveStream(device: device)
                }
            }
            .foregroundStyle(.white)
            .listRowBackground(Color.blue)
        }
    }
}

struct SonyCameraSettingsView: View {
    let model: Model
    @ObservedObject var sonyCameras: SettingsSonyCameras
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        Form {
            Section {
                NameEditView(name: $device.name, existingNames: sonyCameras.devices)
            }
            SonyCameraSelectDeviceSettingsView(device: device)
            SonyCameraConnectionSettingsView(model: model, device: device, status: model.statusOther)
            SonyCameraRtmpSettingsView(
                device: device,
                status: model.statusOther,
                rtmpServer: model.database.rtmpServer
            )
            SonyCameraStreamSettingsView(device: device)
            Section {
                HCenter {
                    Text(formatSonyCameraState(device.state))
                }
            }
            SonyCameraStartStopButtonSettingsView(model: model, device: device)
        }
        .navigationTitle("Sony camera")
    }
}
