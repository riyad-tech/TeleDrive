import SwiftUI
import TeleDriveCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("teleDrive.theme") private var theme = "System"
    @State private var showResetAlert = false
    @State private var isBusy = false

    var body: some View {
        Form {
            Section("Appearance & Desktop") {
                Picker("Theme", selection: $theme) {
                    Text("System").tag("System")
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: theme) { _, value in model.themeChoice = value }

                Toggle("Show Menu Bar Extra", isOn: $model.showMenuBarExtra)
                Toggle("Enable macOS Notifications", isOn: $model.notificationsEnabled)
            }

            Section("Telegram Account") {
                LabeledContent("Status", value: model.authState.statusDescription)
                if let user = model.currentUser {
                    LabeledContent("Account", value: user.displayName)
                    if let handle = user.formattedHandle {
                        LabeledContent("Username", value: handle)
                    }
                    if !user.phoneNumber.isEmpty {
                        LabeledContent("Phone", value: "+\(user.phoneNumber)")
                    }
                }
                LabeledContent("Network", value: model.connectionState.label)
                LabeledContent("API ID", value: model.telegram.savedAPIIDString().isEmpty ? "Not configured" : model.telegram.savedAPIIDString())
                LabeledContent("API Hash", value: model.telegram.hasSavedCredentials() ? "Stored in Keychain" : "Not configured")
                LabeledContent("Database Encryption", value: model.telegram.hasDatabaseEncryptionKey() ? "AES/SQLCipher Key in Keychain" : "Not initialized")

                HStack {
                    Button(model.isConnected ? "Manage Account" : "Connect / Sign In") {
                        model.connect()
                    }
                    .buttonStyle(.borderedProminent)

                    if model.isConnected {
                        Button("Sign Out") {
                            Task {
                                isBusy = true
                                defer { isBusy = false }
                                await model.logOut()
                            }
                        }
                        .disabled(isBusy)
                    }

                    Button("Reset Account", role: .destructive) {
                        showResetAlert = true
                    }
                    .disabled(isBusy)
                }
            }

            Section("Storage") {
                LabeledContent("Active destination", value: model.storageDestination?.title ?? "Telegram Saved Messages")
                LabeledContent("Configured destinations", value: "\(max(1, model.destinations.count))")
                LabeledContent("Indexed files", value: "\(model.files.count) (\(model.formattedTotalStoredSize))")
                Button("Clear Quick Look Preview Cache") {
                    model.previewCache.clearCache()
                    model.statusMessage = "Cleared Quick Look preview cache."
                }
                Text("Virtual folders, local display names, and transfer queues are stored locally in SQLite. Telegram remains the remote file store.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                LabeledContent("Version", value: "0.5.0 (Phase 4)")
                LabeledContent("Engine", value: "Telegram TDLib (1.8.71)")
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 540, height: 520)
        .confirmationDialog(
            "Reset Telegram account and local session?",
            isPresented: $showResetAlert,
            titleVisibility: .visible
        ) {
            Button("Reset Session & Keep API Credentials", role: .destructive) {
                Task {
                    isBusy = true
                    defer { isBusy = false }
                    await model.resetAccount(clearAPICredentials: false)
                }
            }
            Button("Reset Everything (Clear API Credentials)", role: .destructive) {
                Task {
                    isBusy = true
                    defer { isBusy = false }
                    await model.resetAccount(clearAPICredentials: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the local encrypted TDLib database and signs out on this Mac. Your files in Telegram are untouched.")
        }
    }
}
