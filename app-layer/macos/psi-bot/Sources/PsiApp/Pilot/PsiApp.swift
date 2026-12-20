import AppKit
import SwiftUI
import PsiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct PsiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            MainWindowView(store: store)
                .frame(minWidth: 720, minHeight: 520)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    store.showSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Bot…") {
                    store.showNewBotSheet = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("All Bots…") {
                    store.showDirectorySheet = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button("Clear Current Chat") {
                    store.clearCurrentConversation()
                }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
            }

            CommandMenu("Bots") {
                ForEach(0..<6, id: \.self) { index in
                    if store.bots.indices.contains(index) {
                        let bot = store.bots[index]
                        Button(bot.name) {
                            store.selectBot(atIndex: index)
                        }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    }
                }
            }
        }
    }
}
