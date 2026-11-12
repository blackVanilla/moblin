import SwiftUI

private struct AccsoonSeeMoDeviceSettingsView: View {
    let model: Model
    @ObservedObject var accsoonSeeMo: SettingsAccsoonSeeMo
    @ObservedObject var device: SettingsAccsoonSeeMoDevice

    var body: some View {
        NavigationLink {
            Form {
                Section {
                    NameEditView(name: $device.name, existingNames: accsoonSeeMo.devices)
                        .onChange(of: device.name) { _ in
                            model.updateAccsoonSeeMoVideoSourcesAndMics()
                        }
                    TextItemLocalizedView(name: "Serial number", value: device.serialNumber)
                }
                Section {
                    TextEditNavigationView(
                        title: String(localized: "Latency"),
                        value: String(device.latency),
                        onChange: isValidIngestLatency,
                        onSubmit: {
                            guard let latency = Int32($0) else {
                                return
                            }
                            device.latency = latency
                            model.restartAccsoonSeeMoDevice(device: device)
                        },
                        footers: [String(localized: "5 or more milliseconds. 100 ms by default.")],
                        keyboardType: .numbersAndPunctuation,
                        valueFormat: { "\($0) ms" }
                    )
                } footer: {
                    Text("The higher, the lower risk of stuttering.")
                }
            }
            .navigationTitle("Adapter")
        } label: {
            Text(device.name)
        }
    }
}

struct AccsoonSeeMoSettingsView: View {
    let model: Model
    @ObservedObject var accsoonSeeMo: SettingsAccsoonSeeMo

    private func deleteDevice(at indexes: IndexSet) {
        for index in indexes {
            model.stopAccsoonSeeMoDevice(device: accsoonSeeMo.devices[index])
        }
        accsoonSeeMo.devices.remove(atOffsets: indexes)
        model.updateAccsoonSeeMoVideoSourcesAndMics()
    }

    var body: some View {
        NavigationLink {
            Form {
                Section {
                    Text("""
                    Accsoon SeeMo HDMI adapters allow Moblin to use the HDMI output of any camera as \
                    video source and mic. Connect the adapter to the USB port of this device.
                    """)
                }
                Section {
                    List {
                        ForEach(accsoonSeeMo.devices) { device in
                            AccsoonSeeMoDeviceSettingsView(model: model,
                                                           accsoonSeeMo: accsoonSeeMo,
                                                           device: device)
                                .contextMenuDeleteButton {
                                    if let offsets = makeOffsets(accsoonSeeMo.devices, device.id) {
                                        deleteDevice(at: offsets)
                                    }
                                }
                        }
                        .onDelete(perform: deleteDevice)
                    }
                } header: {
                    Text("Adapters")
                } footer: {
                    VStack(alignment: .leading) {
                        Text("An adapter is added automatically the first time it is connected.")
                        Text("")
                        SwipeLeftToDeleteHelpView(kind: String(localized: "an adapter"))
                    }
                }
            }
            .navigationTitle(String("Accsoon SeeMo"))
        } label: {
            HStack {
                Text(String("Accsoon SeeMo"))
                Spacer()
                GrayTextView(text: String(accsoonSeeMo.devices.count))
            }
        }
    }
}
