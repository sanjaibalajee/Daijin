import SwiftUI

/// The four places: the map, the journal, the money unless it was put away and,
/// where there is a server, friends. Capture is a button on the map, never a tab.
struct MainTabs: View {
    enum Destination: String, Hashable {
        case map, journal, money, friends

        static let tint: [Destination: Tint] = [.map: .sea, .journal: .rose, .money: .leaf, .friends: .honey]
    }

    @Environment(AppModel.self) private var model

    var body: some View {
        TabView(selection: selection) {
            Tab(value: Destination.map) { MapView().lit(.sea) } label: { label("Map", "map") }
            Tab(value: Destination.journal) { JournalView().lit(.rose) } label: { label("Journal", "book") }
            // Unless the user has put it away.
            if model.isMoneyShown {
                Tab(value: Destination.money) { HomeView().lit(.leaf) } label: { label("Money", "indianrupeesign.circle") }
                    // What waits in Review. Zero hides the badge.
                    .badge(model.reviewItems.count)
            }
            // Without a server there is nobody to be friends with.
            if model.social.isOffered {
                Tab(value: Destination.friends) { FriendsView().lit(.honey) } label: { label("Friends", "person.2") }
                    // Who asked to be a friend and waits for an answer.
                    .badge(model.social.badge)
            }
        }
        // The tab in front takes the color of its own page.
        .tint((Destination.tint[front] ?? .persimmon).color)
        // Signed out, Friends has nothing to scroll that would bring the bar back.
        .minimizesTabBar(front != .friends || model.social.phase == .ready)
        // A reminder is about money, whatever was in front.
        .onChange(of: model.wantsWeek || model.wantsBills, initial: true) { _, wants in
            guard wants else { return }
            if model.isMoneyShown { model.tab = .money } else { model.leaveMoney() }
        }
    }

    /// The map stands in for a tab that isn't there.
    private var front: Destination {
        switch model.tab {
        case .friends where !model.social.isOffered, .money where !model.isMoneyShown: .map
        default: model.tab
        }
    }

    /// Tapping the tab in front again goes back to its first page.
    private var selection: Binding<Destination> {
        Binding { front } set: { tab in
            if tab == model.tab, tab == .money { model.moneyPath = [] }
            model.tab = tab
        }
    }

    /// Outline icons like everywhere else.
    private func label(_ title: String, _ symbol: String) -> some View {
        Label { Text(title) } icon: {
            if let outline = Self.outline(symbol) { Image(uiImage: outline) } else { Image(systemName: symbol) }
        }
    }

    /// The tab bar swaps any symbol for its filled twin, whatever the environment
    /// asks for, so it is handed the outline as a finished drawing. Tab icons keep
    /// one size at every text size, so nothing is lost by fixing it here.
    private static func outline(_ symbol: String) -> UIImage? {
        if let drawn = outlines[symbol] { return drawn }
        let shape = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        guard let source = UIImage(systemName: symbol, withConfiguration: shape) else { return nil }
        let drawn = UIGraphicsImageRenderer(size: source.size).image { _ in source.draw(at: .zero) }
            .withRenderingMode(.alwaysTemplate)
        outlines[symbol] = drawn
        return drawn
    }

    private static var outlines: [String: UIImage] = [:]
}

private extension View {
    /// The light of a tab's pages. Controls on them stay in ink.
    func lit(_ tint: Tint) -> some View { environment(\.pageTint, tint).tint(.primary) }
}
