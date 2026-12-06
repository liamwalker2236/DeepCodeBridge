import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
public final class LaunchAtLoginController {
    public static let shared = LaunchAtLoginController()
    public private(set) var lastError: String?

    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Only a real .app bundle can register with ServiceManagement. Debug runs
    /// from swift build skip registration instead of failing the whole launch.
    public func synchronize(desired: Bool) {
        guard Bundle.main.bundleURL.pathExtension.lowercased() == "app" else { return }
        do {
            if desired {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}
