import SwiftUI

struct AccsoonSeeMoSettingsView: View {
    let model: Model
    @ObservedObject var accsoonSeeMo: SettingsAccsoonSeeMo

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
                    TextEditNavigationView(
                        title: String(localized: "Latency"),
                        value: String(accsoonSeeMo.latency),
                        onChange: isValidIngestLatency,
                        onSubmit: {
                            guard let latency = Int32($0) else {
                                return
                            }
                            accsoonSeeMo.latency = latency
                            model.reloadAccsoonSeeMo()
                        },
                        footers: [String(localized: "5 or more milliseconds. 100 ms by default.")],
                        keyboardType: .numbersAndPunctuation,
                        valueFormat: { "\($0) ms" }
                    )
                    .disabled(accsoonSeeMo.enabled)
                } footer: {
                    Text("The higher, the lower risk of stuttering.")
                }
            }
            .navigationTitle(String("Accsoon SeeMo"))
        } label: {
            Toggle(isOn: $accsoonSeeMo.enabled) {
                Text(String("Accsoon SeeMo"))
            }
            .onChange(of: accsoonSeeMo.enabled) { _ in
                model.reloadAccsoonSeeMo()
                model.updateAccsoonSeeMoVideoSourcesAndMics()
            }
        }
    }
}
