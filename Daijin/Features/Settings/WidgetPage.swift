import DaijinCore
import SwiftUI

/// The widget as it would look now, and how to get it. iOS lets no app put one
/// on the Home Screen by itself.
struct WidgetPage: View {
    @Environment(AppModel.self) private var model
    @State private var shown: (content: WidgetSnapshot.Content, picture: UIImage?)?

    private struct LoadKey: Equatable {
        var journal: Int
        var friends: Int
    }

    var body: some View {
        Page {
            VStack(spacing: Space.medium) {
                if let shown {
                    tile(shown.content, shown.picture, .small).frame(width: 158, height: 158)
                    tile(shown.content, shown.picture, .medium).frame(maxWidth: 338).frame(height: 158)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 158 * 2 + Space.medium)
            .padding(.vertical, Space.large)
            .fadesIn(once: shown != nil)
            step("hand.tap", "Hold the Home Screen")
            step("plus", "Tap Edit, then Add Widget")
            step("magnifyingglass", "Search for Daijin")
            step("slider.horizontal.3", "Hold the widget to choose what it shows").accessibilityIdentifier("widget-choose")
        }
        .navigationTitle("Widget")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: LoadKey(journal: model.journalRevision, friends: model.social.revision)) {
            // The picks are worked out for the map, which may not have opened yet.
            if model.round.loaded != model.ledger { await model.round.load() }
            shown = await model.widget.preview()
        }
    }

    /// A widget is a tile, wherever it stands.
    private func tile(_ content: WidgetSnapshot.Content, _ picture: UIImage?, _ shape: WidgetFace.Shape) -> some View {
        WidgetFace(content: content, picture: picture, shape: shape)
            .padding(Space.medium)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.surfaceRaised, in: .rect(cornerRadius: 24, style: .continuous))
            .accessibilityIdentifier(shape == .small ? "widget-small" : "widget-medium")
    }

    private func step(_ symbol: String, _ words: String) -> some View {
        HStack(spacing: Space.medium) {
            IconSlot(symbol)
            Text(words)
        }
        .accessibilityElement(children: .combine)
    }
}
