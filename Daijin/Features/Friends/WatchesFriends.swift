import DaijinCore
import SwiftUI

/// How often a page looks whether friends did something, while it is in front.
enum FriendsPace {
    /// Somebody is waiting for an answer, such as beside a friend who scans the code.
    case closely
    /// Friends is open and nothing in particular is expected.
    case calmly

    var seconds: TimeInterval { self == .closely ? 5 : 45 }
    /// Nobody waits longer than this for one answer. Pulling down asks again.
    var lasts: TimeInterval { self == .closely ? 180 : .infinity }
}

extension View {
    /// Keeps up with friends while this page is in front and the app is too.
    func watchesFriends(_ pace: FriendsPace = .closely, isOn: Bool = true) -> some View { modifier(WatchesFriends(pace: pace, isOn: isOn)) }
}

private struct WatchesFriends: ViewModifier {
    var pace: FriendsPace
    var isOn: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let isWatching = isOn && scenePhase == .active
        content.task(id: isWatching) {
            guard isWatching else { return }
            // Coming to the page is a reason to look, unless that was just done.
            await app.social.look(after: 5)
            let began = Date.now
            while Date.now.timeIntervalSince(began) < pace.lasts {
                do { try await Task.sleep(for: .seconds(pace.seconds)) } catch { return }
                await app.social.look(after: pace.seconds - 1)
            }
        }
    }
}
