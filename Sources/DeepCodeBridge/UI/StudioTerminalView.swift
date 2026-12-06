import AppKit
import SwiftUI
import SwiftTerm

struct StudioTerminalConfiguration: Equatable {
    var projectPath: String
    var executable: String
    var arguments: [String]
    var environment: [String]
    var title: String
}

/// Bridges SwiftTerm's AppKit terminal into SwiftUI. A token change restarts
/// the child process without rebuilding the whole Studio screen.
struct StudioTerminalView: NSViewRepresentable {
    let configuration: StudioTerminalConfiguration
    let restartToken: UUID
    let onExit: @MainActor (Int32?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(restartToken: restartToken, onExit: onExit)
    }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let terminal = LocalProcessTerminalView(frame: .zero)
        terminal.processDelegate = context.coordinator
        terminal.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        terminal.nativeBackgroundColor = NSColor(red: 0.055, green: 0.055, blue: 0.066, alpha: 1)
        terminal.nativeForegroundColor = NSColor(red: 0.92, green: 0.92, blue: 0.94, alpha: 1)
        terminal.caretColor = NSColor(red: 0.92, green: 0.92, blue: 0.94, alpha: 1)
        context.coordinator.start(terminal, configuration: configuration)
        return terminal
    }

    func updateNSView(_ terminal: LocalProcessTerminalView, context: Context) {
        guard context.coordinator.restartToken != restartToken else { return }
        context.coordinator.restartToken = restartToken
        context.coordinator.start(terminal, configuration: configuration)
    }

    @MainActor
    final class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        var restartToken: UUID
        let onExit: @MainActor (Int32?) -> Void
        private var running = false

        init(restartToken: UUID, onExit: @escaping @MainActor (Int32?) -> Void) {
            self.restartToken = restartToken
            self.onExit = onExit
        }

        func start(_ terminal: LocalProcessTerminalView, configuration: StudioTerminalConfiguration) {
            if running {
                terminal.terminate()
            }
            terminal.window?.makeFirstResponder(terminal)
            running = true
            terminal.startProcess(
                executable: configuration.executable,
                args: configuration.arguments,
                environment: configuration.environment,
                execName: configuration.title,
                currentDirectory: configuration.projectPath
            )
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            running = false
            onExit(exitCode)
        }

        func processFailedToStart(source: TerminalView, error: LocalProcessError) {
            running = false
            onExit(nil)
        }
    }
}
