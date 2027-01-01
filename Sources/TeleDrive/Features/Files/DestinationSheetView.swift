import SwiftUI
import TeleDriveCore

struct DestinationSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var discoveredChannels: [StorageDestination] = []
    @State private var isLoading = false
    @State private var newChannelTitle = ""
    @State private var newChannelDescription = "Private TeleDrive cloud storage channel"
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Storage Destination").font(.title2.bold())
                    Text("Only private Telegram channels are eligible for cloud storage.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            GroupBox("Create New Private Channel") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Channel Name (e.g. TeleDrive Vault)", text: $newChannelTitle)
                        .textFieldStyle(.roundedBorder)
                    TextField("Description", text: $newChannelDescription)
                        .textFieldStyle(.roundedBorder)
                    Button("Create & Activate Channel") {
                        Task { await createChannel() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || newChannelTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(6)
            }

            GroupBox("Your Existing Private Channels") {
                VStack(alignment: .leading, spacing: 8) {
                    if isLoading {
                        ProgressView("Loading private channels…")
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 12)
                    } else if discoveredChannels.isEmpty {
                        Text("No additional private channels found in your main chat list.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        List(discoveredChannels) { channel in
                            HStack {
                                Image(systemName: "lock.shield")
                                    .foregroundStyle(Color.accentColor)
                                Text(channel.title).font(.body)
                                Spacer()
                                let alreadyAdded = model.destinations.contains(where: { $0.chatID == channel.chatID })
                                if alreadyAdded {
                                    Text("Added").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button("Add") {
                                        model.addDestination(channel)
                                        dismiss()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .frame(height: 150)
                    }
                }
                .padding(4)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Spacer()

            HStack {
                Button("Refresh List") { Task { await loadChannels() } }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(22)
        .frame(width: 480, height: 480)
        .task {
            await loadChannels()
        }
    }

    private func loadChannels() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            discoveredChannels = try await model.fileManagerService.discoverPrivateChannels()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createChannel() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await model.createPrivateChannel(title: newChannelTitle, description: newChannelDescription)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
