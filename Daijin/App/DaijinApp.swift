import AppIntents
import DaijinCore
import GoogleSignIn
import SwiftUI

@main
struct DaijinApp: App {
    @State private var model: AppModel
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate

    init() {
        let model = AppModel(configuration: .current)
        _model = State(initialValue: model)
        // An automation runs without any screen, so this can't wait for one.
        AppDependencyManager.shared.add(dependency: model)
        // Set before launch ends, or a tap that starts the app is lost.
        NudgeTap.shared.listen(for: model)
        TroubleLog.shared.listen { Task { @MainActor in model.mentionCrash() } }
        SwitcherCover.shared.listen(for: model)
        PushDelegate.desk = model.social.pushes
        AppDoor.openCamera = { model.openCamera() }
        #if DEBUG
        TapRehearsal.listen(for: model)
        #endif

        // The Review count stays in black and white like everything else.
        let bar = UITabBarAppearance()
        for item in [bar.stackedLayoutAppearance, bar.inlineLayoutAppearance, bar.compactInlineLayoutAppearance] {
            for state in [item.normal, item.selected] {
                state.badgeBackgroundColor = .label
                state.badgeTextAttributes = [.foregroundColor: UIColor.systemBackground]
            }
        }
        UITabBar.appearance().standardAppearance = bar
        // The map never scrolls, so its bar is always the "at the edge" one, and
        // before iOS 26 that would be a bar with nothing behind it over the map.
        UITabBar.appearance().scrollEdgeAppearance = bar
        // The glass bar takes the count's colours from the item, not from the bar.
        UITabBarItem.appearance().badgeColor = .label
        for state in [UIControl.State.normal, .selected] {
            UITabBarItem.appearance().setBadgeTextAttributes([.foregroundColor: UIColor.systemBackground], for: state)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.primary)
                .onOpenURL { url in
                    if url.isFileURL {
                        if OpenedStatement.isOne(url) { model.openStatement(url) } else { model.openBackup(url) }
                    } else if let invite = FriendInvite(url, host: FriendInvite.hostOfThisBuild) {
                        model.social.take(invite)
                    } else if let link = WidgetLink(url) {
                        model.widget.open(link)
                    } else {
                        GIDSignIn.sharedInstance.handle(url)
                    }
                }
        }
        .backgroundTask(.appRefresh(FriendNotices.task)) {
            // Asked for again first: each request is good for one look.
            await model.social.notices.schedule()
            await model.gmail.schedule()
            await model.capture.refresh()
            // Side by side, because iOS gives half a minute for both.
            async let friends: Void = model.social.refreshInBackground()
            await model.gmail.refreshInBackground()
            await friends
        }
    }
}
