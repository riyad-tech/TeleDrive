import SwiftUI

@main
struct TeleDriveApp: App {
    @StateObject private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(appModel.themeChoice == "Light" ? .light : (appModel.themeChoice == "Dark" ? .dark : nil))
                .frame(minWidth: 920, minHeight: 620)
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
