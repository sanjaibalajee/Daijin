import DaijinCore
import SwiftUI
import WidgetKit

/// A friend's latest visit, the user's own photo from this day, today's pick,
/// or the cat: the first there is. Or, where the user chose so, their own
/// memories or one friend. `WidgetSnapshot` decides, and this draws it.
struct VisitWidget: Widget {
    var body: some WidgetConfiguration {
        // The same kind as before there was a choice, so that a placed widget stays.
        AppIntentConfiguration(kind: WidgetShelf.kind, intent: VisitWidgetIntent.self, provider: VisitProvider()) { entry in
            VisitWidgetView(entry: entry)
        }
        .configurationDisplayName("Daijin")
        .description("Friends’ visits, your photos and a new place each day.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct VisitEntry: TimelineEntry {
    var date: Date
    var content: WidgetSnapshot.Content
    /// Where its picture is, read only when it is drawn.
    var picture: URL?
}

struct VisitProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> VisitEntry { VisitEntry(date: .now, content: .cat) }

    func snapshot(for configuration: VisitWidgetIntent, in context: Context) async -> VisitEntry {
        entries(for: configuration.choice)[0]
    }

    func timeline(for configuration: VisitWidgetIntent, in context: Context) async -> Timeline<VisitEntry> {
        // The app says when there is news. Until then every change is known already.
        Timeline(entries: entries(for: configuration.choice), policy: .never)
    }

    /// Never empty: the first one is what shows now.
    private func entries(for choice: WidgetChoice) -> [VisitEntry] {
        let shelf = WidgetShelf(), now = Date.now
        return (shelf?.read() ?? WidgetSnapshot()).turns(choice, from: now, calendar: .autoupdatingCurrent).map { turn in
            VisitEntry(date: turn.date, content: turn.content, picture: turn.content.photo.flatMap { shelf?.picture($0) })
        }
    }
}

struct VisitWidgetView: View {
    var entry: VisitEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        WidgetFace(content: entry.content, picture: entry.picture.flatMap { UIImage(contentsOfFile: $0.path(percentEncoded: false)) }, shape: shape)
            .widgetURL(entry.content.link?.url)
            .containerBackground(Color("Ground"), for: .widget)
    }

    private var shape: WidgetFace.Shape {
        switch family {
        case .accessoryCircular: .circle
        case .accessoryRectangular: .line
        case .systemMedium: .medium
        default: .small
        }
    }
}
