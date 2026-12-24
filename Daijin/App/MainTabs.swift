import SwiftUI

struct MainTabs: View {
    enum Destination: Hashable { case home, activity, review }

    @Environment(AppModel.self) private var model
    @State private var selection = Self.first

    /// Debug builds can open on any tab, to look at a screen without tapping there.
    private static var first: Destination {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "startTab") {
        case "activity": return .activity
        case "review": return .review
        default: break
        }
        #endif
        return .home
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house.fill", value: Destination.home) {
                HomeView()
            }
            Tab("Activity", systemImage: "list.bullet", value: Destination.activity) {
                ActivityView()
            }
            Tab("Review", systemImage: "tray.full.fill", value: Destination.review) {
                ReviewView()
            }
            // Zero hides the badge.
            .badge(model.reviewItems.count)
        }
        .minimizesTabBar()
        .onChange(of: model.requestedTab, initial: true) { _, tab in
            guard let tab else { return }
            selection = tab
            model.requestedTab = nil
        }
    }
}
