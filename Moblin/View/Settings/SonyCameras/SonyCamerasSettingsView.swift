import SwiftUI

private struct SonyCameraSettingsWrapperView: View {
    let model: Model
    @ObservedObject var sonyCameras: SettingsSonyCameras
    @ObservedObject var device: SettingsSonyCamera

    var body: some View {
        NavigationLink {
            SonyCameraSettingsView(model: model, sonyCameras: sonyCameras, device: device)
        } label: {
            HStack {
                DraggableItemPrefixView()
                Text(device.name)
                Spacer()
                GrayTextView(text: formatSonyCameraState(device.state))
            }
        }
    }
}

private struct CreateSonyCameraView: View {
    let sonyCameras: SettingsSonyCameras
    @Binding var presenting: Bool
    @StateObject private var device = SettingsSonyCamera()
    @State private var existingNames: [String] = []
    @State private var name = ""

    private func create() {
        device.name = makeCreateName(
            name: name,
            baseName: SettingsSonyCamera.baseName,
            existingNames: sonyCameras.devices
        )
        sonyCameras.devices.append(device)
        presenting = false
    }

    var body: some View {
        NavigationStack {
            Form {
                CreateNameSectionView(name: $name,
                                      baseName: SettingsSonyCamera.baseName,
                                      existingNames: existingNames)
                SonyCameraSelectDeviceSettingsView(device: device)
                Section {
                    TextButtonView("Create") {
                        create()
                    }
                    .disabled(nameInUseError(name: name.trim(), existingNames: existingNames) != nil
                        || device.bluetoothPeripheralId == nil)
                }
            }
            .onAppear {
                existingNames = sonyCameras.devices.map(\.name)
            }
            .navigationTitle("Create device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseToolbar(presenting: $presenting)
            }
        }
    }
}

struct SonyCamerasSettingsView: View {
    let model: Model
    @ObservedObject var sonyCameras: SettingsSonyCameras
    @State private var presentingCreate = false

    var body: some View {
        Form {
            Section {
                List {
                    ForEach(sonyCameras.devices) { device in
                        SonyCameraSettingsWrapperView(
                            model: model,
                            sonyCameras: sonyCameras,
                            device: device
                        )
                        .contextMenuDeleteButton {
                            if let offsets = makeOffsets(sonyCameras.devices, device.id) {
                                model.removeSonyCameras(offsets: offsets)
                            }
                        }
                    }
                    .onMove { froms, to in
                        sonyCameras.devices.move(fromOffsets: froms, toOffset: to)
                    }
                    .onDelete(perform: model.removeSonyCameras)
                }
                CreateButtonView {
                    presentingCreate = true
                }
                .sheet(isPresented: $presentingCreate) {
                    CreateSonyCameraView(sonyCameras: sonyCameras, presenting: $presentingCreate)
                }
            } header: {
                Text("Devices")
            } footer: {
                VStack(alignment: .leading) {
                    Text(
                        "Start and stop the network streaming built into cameras like ZV-E10 II, FX3 and FX30."
                    )
                    Text("")
                    SwipeLeftToDeleteHelpView(kind: String(localized: "a device"))
                }
            }
            Section {
                NavigationLink {
                    SonyCameraUsbSettingsView(
                        model: model,
                        sonyCameras: sonyCameras,
                        usb: model.sonyCameraUsbProvider
                    )
                } label: {
                    Label("USB control", systemImage: "cable.connector")
                }
            }
        }
        .navigationTitle("Sony cameras")
    }
}
