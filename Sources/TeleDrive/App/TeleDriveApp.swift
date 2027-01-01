import AppKit
import SwiftUI
import TeleDriveCore

@main
struct TeleDriveApp: App {
    @StateObject private var appModel = AppModel()
    @AppStorage(AppPreferencesStore.Keys.showMenuBarExtra) private var showMenuBarExtra = true
    @Environment(\.openWindow) private var openWindow

    /// Deduplicating binding prevents macOS `MenuBarExtraController` KVO write-backs from
    /// triggering infinite SwiftUI AttributeGraph invalidation loops.
    private var safeMenuBarBinding: Binding<Bool> {
        Binding(
            get: { showMenuBarExtra },
            set: { newValue in
                if showMenuBarExtra != newValue {
                    showMenuBarExtra = newValue
                }
            }
        )
    }

    var body: some Scene {
        WindowGroup("TeleDrive", id: "main") {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(
                    appModel.themeChoice == "Light"
                        ? .light
                        : (appModel.themeChoice == "Dark" ? .dark : nil)
                )
                .frame(minWidth: 960, minHeight: 640)
                .task {
                    await appModel.bootstrap()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    appModel.shutdown()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                    appModel.handleSystemSleep()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    appModel.handleSystemWake()
                }
        }
        .defaultSize(width: 1120, height: 720)
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About TeleDrive") {
                    openWindow(id: "about")
                }
            }
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(replacing: .newItem) {
                Button("New Virtual Folder…") {
                    appModel.triggerNewFolder()
                }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(!appModel.isConnected)
            }
            CommandMenu("TeleDrive") {
                Button("Upload Files…") {
                    appModel.presentUploadPanel()
                }
                .keyboardShortcut("u", modifiers: [.command])
                .disabled(!appModel.isConnected)

                Button("Upload Folder…") {
                    appModel.presentUploadFolderPanel()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!appModel.isConnected)

                Button("Search Files") {
                    appModel.triggerSearchFocus()
                }
                .keyboardShortcut("f", modifiers: [.command])

                Button("Toggle File Inspector") {
                    appModel.isShowingInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command])

                Divider()

                Button("Grid View") {
                    appModel.viewMode = .grid
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("List View") {
                    appModel.viewMode = .list
                }
                .keyboardShortcut("2", modifiers: [.command])

                Divider()

                Button("Sync with Telegram") {
                    Task { await appModel.refreshFiles(fullReconcile: true) }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(!appModel.isConnected || appModel.isSyncing)

                Divider()

                Button("Check for Updates…") {
                    appModel.isShowingUpdateSheet = true
                }
            }
        }

        MenuBarExtra(
            "TeleDrive",
            systemImage: "cloud.fill",
            isInserted: safeMenuBarBinding
        ) {
            MenuBarExtraView()
                .environmentObject(appModel)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(appModel)
        }

        Window("About TeleDrive", id: "about") {
            AboutTeleDriveView()
        }
        .windowResizability(.contentSize)
    }
}
