import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("telegram.apiID") private var apiIDText = ""
    @AppStorage("teleDrive.theme") private var theme = "System"

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $theme) {
                    Text("System").tag("System")
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: theme) { _, value in model.themeChoice = value }
            }
            Section("Telegram") {
                LabeledContent("Connection", value: model.isConnected ? "Connected" : "Not connected")
                TextField("API ID", text: $apiIDText)
                LabeledContent("API hash", value: KeychainStore.read("telegram.apiHash") == nil ? "Not configured" : "Stored in Keychain")
                Button("Connect / Sign in") { model.connect() }
            }
            Section("Storage") {
                LabeledContent("Storage location", value: "Telegram Saved Messages")
                Text("File metadata is intended to be indexed locally. Telegram remains the remote file store.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("About") {
                LabeledContent("Version", value: "0.1.0 (Development)")
                LabeledContent("Engine", value: "Telegram TDLib")
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 520, height: 480)
    }
}
