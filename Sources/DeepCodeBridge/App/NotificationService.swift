import Foundation
import UserNotifications

@MainActor
public final class NotificationService {
    public static let shared = NotificationService()
    private var requested = false
    private var lastNotificationAt: [String: Date] = [:]

    public init() {}

    public func configure(enabled: Bool) async {
        guard enabled else { return }
        await requestAuthorizationIfNeeded()
    }

    public func requestAuthorizationIfNeeded() async {
        guard !requested else { return }
        requested = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    public func notify(
        title: String,
        body: String,
        identifier: String,
        minimumInterval: TimeInterval = 3
    ) async {
        if let last = lastNotificationAt[identifier], Date().timeIntervalSince(last) < minimumInterval {
            return
        }
        lastNotificationAt[identifier] = Date()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: identifier + "-" + UUID().uuidString,
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    public func notifyTurnComplete(_ record: TrafficRecord) async {
        let title = record.outcome == .success ? "DeepCode turn complete" : "DeepCode proxy needs attention"
        let status = record.outcome == .success ? "Completed" : (record.errorMessage ?? record.statusCode.map { "HTTP \($0)" } ?? record.outcome.label)
        let latency = record.latencyMilliseconds.map { " · \(String(format: "%.1f", Double($0) / 1_000))s" } ?? ""
        await notify(
            title: title,
            body: "\(record.source.rawValue) · \(record.routedModel.isEmpty ? record.requestedModel : record.routedModel) · \(status)\(latency)",
            identifier: "turn"
        )
    }

    public func notifyEngineAttention(_ status: EngineBridgeStatus) async {
        await notify(
            title: "\(status.session.engine.displayName) needs attention",
            body: status.error ?? status.statusLine,
            identifier: "engine-\(status.session.id)"
        )
    }
}
