import GoogleSignIn
import SwiftUI

@main
struct DaijinApp: App {
    @State private var model = AppModel(configuration: .current)

    init() {
        // The Review count stays in black and white like everything else.
        let bar = UITabBarAppearance()
        for item in [bar.stackedLayoutAppearance, bar.inlineLayoutAppearance, bar.compactInlineLayoutAppearance] {
            for state in [item.normal, item.selected] {
                state.badgeBackgroundColor = .label
                state.badgeTextAttributes = [.foregroundColor: UIColor.systemBackground]
            }
        }
        UITabBar.appearance().standardAppearance = bar
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.primary)
                .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
        }
    }
}
