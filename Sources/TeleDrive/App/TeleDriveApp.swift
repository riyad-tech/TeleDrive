import AppKit
import SwiftUI
import TeleDriveCore

@main
struct TeleDriveApp: App {
    @StateObject private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(
                    appModel.themeChoice == "Light"
                        ? .light
                        : (appModel.themeChoice == "Dark" ? .dark : nil)
                )
                .frame(minWidth: 920, minHeight: 620)
                .task {
                    await appModel.bootstrap()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    appModel.shutdown()
                }
        }
        .windowStyle(.titleBar)
        .commands {
            SidebarCommands()
        }
        Settings {
            SettingsView()
                .environmentObject(appModel)
        }
    }
}
