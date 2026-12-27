import ActivityKit
import DaijinCore
import Foundation

/// Puts the half hour on the Lock Screen and takes it down again. There is one
/// at a time, for the newest payment.
///
/// iOS lets an app begin one from the background only while an intent like
/// "Record Wallet tap" runs. Nothing can take it down at the minute the time is
/// up unless Daijin happens to run then, so by itself it goes over to a page
/// that counts nothing down.
nonisolated enum PhotoWaitActivity {
    /// Whether it stands there now.
    static func begin(for window: CaptureWindow, at name: String?) async -> Bool {
        await end(keeping: window.sourceItemID)
        guard ActivityAuthorizationInfo().areActivitiesEnabled, window.isOpen(at: .now) else { return false }
        let wait = PhotoWait(window: window.sourceItemID, name: name, opensAt: window.openedAt, closesAt: window.closesAt)
        // Said no to, or too many already: the strip and the reminder are still there.
        let content = ActivityContent(state: PhotoWait.ContentState(), staleDate: window.closesAt)
        return (try? Activity.request(attributes: wait, content: content)) != nil
    }

    /// Takes down every one but this window's.
    @concurrent
    static func end(keeping window: String? = nil) async {
        for activity in Activity<PhotoWait>.activities where activity.attributes.window != window {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
