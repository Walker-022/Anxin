import ActivityKit
import Foundation

@MainActor
enum RestTimer {
    private typealias TimerActivity = Activity<RestAttributes>
    private static var dismissal: Task<Void, Never>?

    enum Failure: LocalizedError {
        case disabled

        var errorDescription: String? {
            "请在系统设置中允许「安心」使用实时活动。应用内倒计时仍可使用。"
        }
    }

    /// Start only from a foreground user action. The caller persists the deadline independently.
    static func start(until end: Date) throws {
        cancel()
        let now = Date()
        guard end > now else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw Failure.disabled }
        let content = ActivityContent(state: RestAttributes.ContentState(start: now, end: end), staleDate: end)
        let activity = try TimerActivity.request(attributes: RestAttributes(), content: content, pushType: nil)
        scheduleDismissal(for: activity)
    }

    private static func scheduleDismissal(for activity: TimerActivity) {
        dismissal?.cancel()
        dismissal = Task {
            let delay = max(0, activity.content.state.end.timeIntervalSinceNow)
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch { return }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    static func cancel() {
        dismissal?.cancel()
        dismissal = nil
        let obsolete = TimerActivity.activities
        Task {
            for item in obsolete { await item.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static func endAll() async {
        dismissal?.cancel()
        dismissal = nil
        for item in TimerActivity.activities { await item.end(nil, dismissalPolicy: .immediate) }
    }

    static func reconcile() async {
        // iOS may suspend our dismissal task. Never rely on a background timer for correctness.
        let activities = TimerActivity.activities.sorted { $0.content.state.end > $1.content.state.end }
        if let latest = activities.first, latest.content.state.end > Date() {
            scheduleDismissal(for: latest)
            for item in activities.dropFirst() { await item.end(nil, dismissalPolicy: .immediate) }
        } else {
            await endAll()
        }
    }
}
