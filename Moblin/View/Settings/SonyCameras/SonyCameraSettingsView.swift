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
    case .waitingForWifiOff:
        String(localized: "Turn off WiFi on the camera")
    case .waitingForWifiOn:
        String(localized: "Turn on WiFi on the camera")
    case .waitingForRemoteShootingOff:
        String(localized: "Check that Remote Shooting is off on the camera")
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

private func formatSonyCameraNetwork(_ network: SonyCameraNetwork) -> String {
    if !network.isOn {
        String(localized: "Off")
    } else {
        network.ssid ?? String(localized: "On")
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
                    device.writtenStreamKey = nil
                    device.network = nil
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

    var body: some View {
        Section {
            if !device.url.isEmpty {
                TextItemLocalizedView(name: "URL", value: device.url)
            }
            if let batteryPercentage = device.batteryPercentage {
                TextItemLocalizedView(name: "Battery", value: "\(batteryPercentage)%")
            }
            if let network = device.network {
                TextItemLocalizedView(name: "WiFi", value: formatSonyCameraNetwork(network))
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

private struct SonyCameraServerAddressView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera
    @ObservedObject var status: StatusOther

    private func addresses() -> [(address: String, image: String)] {
        var addresses = status.ipStatuses.filter { $0.ipType == .ipv4 }.map {
            (address: $0.ipType.formatAddress($0.ip), image: urlImage(interfaceType: $0.interfaceType))
        }
        addresses.append((address: personalHotspotLocalAddress, image: "personalhotspot"))
        if let serverAddress = device.serverAddress,
           !addresses.contains(where: { $0.address == serverAddress })
        {
            addresses.insert((address: serverAddress, image: "questionmark"), at: 0)
        }
        return addresses
    }

    private func formatUrl(address: String?) -> String {
        guard let destination = model.sonyCameraDestination(device: device, address: address) else {
            return ""
        }
        if let port = destination.port {
            return "\(destination.url):\(port)"
        } else {
            return destination.url
        }
    }

    var body: some View {
        Picker("URL", selection: $device.serverAddress) {
            Section("Auto IP address") {
                HStack {
                    Image(systemName: "wifi")
                    Text(formatUrl(address: nil))
                }
                .tag(nil as String?)
            }
            Section("Fixed IP address") {
                ForEach(addresses(), id: \.address) { item in
                    HStack {
                        Image(systemName: item.image)
                        Text(formatUrl(address: item.address))
                    }
                    .tag(item.address as String?)
                }
            }
        }
        .disabled(device.isStarted)
        if device.serverAddress == nil, !status.isConnectedToIpv4WiFi() {
            Text("⚠️ Not connected to an IPv4 WiFi network.")
        }
    }
}

private struct SonyCameraServerSettingsView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera
    @ObservedObject var rtmpServer: SettingsRtmpServer
    @ObservedObject var srtlaServer: SettingsSrtlaServer

    var body: some View {
        Picker("Protocol", selection: $device.serverProtocol) {
            ForEach(SettingsSonyCameraProtocol.allCases, id: \.self) {
                Text($0.rawValue)
            }
        }
        .disabled(device.isStarted)
        switch device.serverProtocol {
        case .rtmp:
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
                SonyCameraServerAddressView(model: model, device: device, status: model.statusOther)
                if !rtmpServer.enabled {
                    Text("⚠️ The RTMP server is not enabled")
                }
            }
        case .srt:
            if srtlaServer.streams.isEmpty {
                Text("No SRT(LA) server streams exists")
            } else {
                Picker("Stream", selection: $device.serverSrtStreamId) {
                    ForEach(srtlaServer.streams) { stream in
                        Text(stream.name)
                            .tag(stream.id)
                    }
                }
                .disabled(device.isStarted)
                SonyCameraServerAddressView(model: model, device: device, status: model.statusOther)
                if !srtlaServer.enabled {
                    Text("⚠️ The SRT(LA) server is not enabled")
                }
            }
        }
    }
}

private struct SonyCameraCustomSettingsView: View {
    @ObservedObject var device: SettingsSonyCamera

    private func changeUrl(value: String) -> String? {
        guard SonyCameraDestination(customUrl: value, latency: 0, streamKey: "") == nil else {
            return nil
        }
        return String(localized: "Malformed URL")
    }

    var body: some View {
        TextEditNavigationView(
            title: String(localized: "URL"),
            value: device.customUrl,
            onChange: changeUrl,
            onSubmit: {
                device.customUrl = $0
            },
            footers: [
                String(localized: "For example rtmp://1.2.3.4:1935/live or srt://1.2.3.4:4000."),
            ]
        )
        .disabled(device.isStarted)
        TextEditNavigationView(
            title: String(localized: "Stream key"),
            value: device.customStreamKey,
            onSubmit: {
                device.customStreamKey = $0
            },
            sensitive: true
        )
        .disabled(device.isStarted)
        if device.customUrl.isEmpty {
            Text("⚠️ Enter the URL the camera should stream to.")
        }
    }
}

private struct SonyCameraSrtLatencyView: View {
    @ObservedObject var device: SettingsSonyCamera

    private func changeLatency(value: String) -> String? {
        guard let latency = UInt16(value), (20 ... 1000).contains(latency) else {
            return String(localized: "SRT latency out of range")
        }
        return nil
    }

    var body: some View {
        TextEditNavigationView(
            title: String(localized: "Latency"),
            value: String(device.srtLatency),
            onChange: changeLatency,
            onSubmit: {
                guard let latency = UInt16($0) else {
                    return
                }
                device.srtLatency = latency
            },
            footers: [String(localized: "20 to 1000 milliseconds. 1000 ms by default.")],
            keyboardType: .numbersAndPunctuation,
            valueFormat: { "\($0) ms" }
        )
        .disabled(device.isStarted)
    }
}

private struct SonyCameraDestinationSettingsView: View {
    let model: Model
    @ObservedObject var device: SettingsSonyCamera
    @ObservedObject var rtmpServer: SettingsRtmpServer
    @ObservedObject var srtlaServer: SettingsSrtlaServer

    private func selectExistingStreams() {
        if let stream = rtmpServer.streams.first,
           !rtmpServer.streams.contains(where: { $0.id == device.serverRtmpStreamId })
        {
            device.serverRtmpStreamId = stream.id
        }
        if let stream = srtlaServer.streams.first,
           !srtlaServer.streams.contains(where: { $0.id == device.serverSrtStreamId })
        {
            device.serverSrtStreamId = stream.id
        }
    }

    var body: some View {
        Section {
            Picker("Type", selection: $device.urlType) {
                ForEach(SettingsDjiDeviceUrlType.allCases, id: \.self) {
                    Text($0.toString())
                }
            }
            .disabled(device.isStarted)
            switch device.urlType {
            case .server:
                SonyCameraServerSettingsView(
                    model: model,
                    device: device,
                    rtmpServer: rtmpServer,
                    srtlaServer: srtlaServer
                )
            case .custom:
                SonyCameraCustomSettingsView(device: device)
            }
            if device.isSrt() {
                SonyCameraSrtLatencyView(device: device)
            }
        } header: {
            Text("Destination")
        } footer: {
            Text("""
            Moblin writes the URL, stream key and stream settings to the camera when you start the live \
            stream, if they have changed. Some cameras only accept changes when their WiFi is off. Moblin \
            then asks you to turn it off and on again.

            The camera cannot stream when Remote Shooting is on in Cnct./Remote Sht. in its network menu.
            """)
        }
        .onAppear {
            selectExistingStreams()
        }
        if device.urlType == .server {
            ShortcutSectionView {
                switch device.serverProtocol {
                case .rtmp:
                    RtmpServerSettingsView(rtmpServer: rtmpServer)
                case .srt:
                    SrtlaServerSettingsView(srtlaServer: srtlaServer)
                }
            }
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
            Toggle("Turn off streaming mode in the camera when stopping", isOn: $device.turnOffStreamingMode)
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
            SonyCameraConnectionSettingsView(model: model, device: device)
            SonyCameraDestinationSettingsView(
                model: model,
                device: device,
                rtmpServer: model.database.rtmpServer,
                srtlaServer: model.database.srtlaServer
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
