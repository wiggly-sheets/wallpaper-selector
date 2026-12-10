import SwiftUI

@main
struct WallpaperSelectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        // MenuBarHost hosts Settings in its own window: a Settings scene does not open in an accessory app. This scene is a placeholder so the Cmd+, command below has a scene to attach to.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .openSettingsWindow, object: nil)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }
    }
}
