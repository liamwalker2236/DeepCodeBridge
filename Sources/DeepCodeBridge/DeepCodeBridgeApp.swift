import AppKit
import SwiftUI

final class DeepCodeBridgeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct DeepCodeBridgeApp: App {
    @NSApplicationDelegateAdaptor(DeepCodeBridgeAppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup(id: "main") {
            MainWindow()
                .environment(appState)
                .preferredColorScheme(.dark)
                .task {
                    await appState.bootstrap()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1260, height: 840)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Bridge") {
                Button("Start Proxy") {
                    Task { await appState.startServer() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(appState.serverState.isRunning)

                Button("Stop Proxy") {
                    appState.stopServer()
                }
                .disabled(!appState.serverState.isRunning)

                Divider()

                Button("Check DeepAI Session") {
                    Task { await appState.checkHealth() }
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(appState)
                .preferredColorScheme(.dark)
        } label: {
            Image(systemName: appState.serverState.isRunning ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
        }
        .menuBarExtraStyle(.window)
    }
}
