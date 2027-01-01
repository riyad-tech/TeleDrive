import SwiftUI
import TeleDriveCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("teleDrive.theme") private var theme = "System"
    @AppStorage(AppPreferencesStore.Keys.showMenuBarExtra) private var showMenuBarExtra = true
    @State private var showResetAlert = false
    @State private var pendingRestoreURL: URL?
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

                Toggle("Show Menu Bar Extra", isOn: $showMenuBarExtra)
                Toggle("Enable macOS Notifications", isOn: $model.notificationsEnabled)
                Toggle("Track Recently Opened Files", isOn: $model.trackRecentlyOpened)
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

            Section("Reliability & Backup") {
                if let health = model.lastHealthReport {
                    LabeledContent(
                        "Database Health",
                        value: health.isHealthy ? "Healthy (Schema v\(health.schemaVersion))" : "Issues detected"
                    )
                }
                if let usage = model.diskUsageReport {
                    LabeledContent("Local Managed Storage", value: usage.formattedTotal)
                }
                HStack {
                    Button("Run Maintenance") {
                        model.runStorageMaintenance()
                    }
                    Button("Backup Database…") {
                        model.presentExportBackupPanel()
                    }
                    Button("Restore Backup…") {
                        pendingRestoreURL = model.selectBackupURLForRestore()
                    }
                    Button("Clear Local Caches") {
                        model.clearLocalCachesAndHistory()
                    }
                }
                Text("Database backups include local folders, display names, and queues only. API credentials and Telegram session keys are never exported. TeleDrive collects zero third-party telemetry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                TeleDriveWordmarkLockup(
                    size: .regular,
                    subtitle: TeleDriveBrandInfo.tagline
                )
                .padding(.vertical, 4)
                LabeledContent("Version", value: "1.0.0")
                LabeledContent("Engine", value: TeleDriveBrandInfo.engineDescription)
                LabeledContent("Developer", value: TeleDriveBrandInfo.developerCredit)
                HStack(alignment: .top, spacing: 12) {
                    SupportCoffeeButton()
                    Spacer()
                    Button("Check for Updates…") {
                        model.isShowingUpdateSheet = true
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 6)
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 560, height: 620)
        .confirmationDialog(
            "Restore TeleDrive database from backup?",
            isPresented: Binding(
                get: { pendingRestoreURL != nil },
                set: { if !$0 { pendingRestoreURL = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let url = pendingRestoreURL {
                Button("Restore \"\(url.lastPathComponent)\"", role: .destructive) {
                    model.restoreDatabaseBackup(from: url, confirmed: true)
                    pendingRestoreURL = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingRestoreURL = nil }
        } message: {
            Text("TeleDrive will save a safety snapshot of your current database before restoring. Telegram remote files are unaffected.")
        }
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
