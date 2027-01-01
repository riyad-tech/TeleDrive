import SwiftUI
import TeleDriveCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            FileBrowserView()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.refreshFiles() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(!model.isConnected)
                Button { model.isShowingImporter = true } label: {
                    Label("Upload", systemImage: "arrow.up.doc")
                }
                .keyboardShortcut("u", modifiers: [.command])
                .disabled(!model.isConnected)
            }
        }
        .fileImporter(isPresented: $model.isShowingImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.importFiles(urls)
            case .failure(let error): model.statusMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $model.isShowingLogin) {
            LoginView()
                .environmentObject(model)
                .frame(width: 480, height: 540)
        }
    }

    private var connectionIndicatorColor: Color {
        guard model.isConnected else { return .secondary }
        switch model.connectionState {
        case .ready: return .green
        case .connecting, .connectingToProxy, .updating: return .orange
        case .waitingForNetwork, .disconnected: return .yellow
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text("TeleDrive").font(.headline)
                    Text("Telegram Cloud").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)

            VStack(alignment: .leading, spacing: 5) {
                Text("LIBRARY").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .padding(.leading, 10)
                ForEach(DriveSection.allCases) { section in
                    Button {
                        model.selectedSection = section
                    } label: {
                        Label(section.rawValue, systemImage: section.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)
                            .background(model.selectedSection == section ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.selectedSection == section ? Color.accentColor : .primary)
                }
            }

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(connectionIndicatorColor).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isConnected ? model.accountName : "Telegram not connected")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        if model.isConnected {
                            Text(model.connectionState.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Button { model.connect() } label: {
                    Label(
                        model.isConnected ? "Account & Session" : "Connect Telegram",
                        systemImage: model.isConnected ? "person.crop.circle" : "person.crop.circle.badge.plus"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(.regularMaterial)
    }
}
