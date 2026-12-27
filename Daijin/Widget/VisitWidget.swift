import DaijinCore
import SwiftUI
import WidgetKit

/// A friend's latest visit, the user's own photo from this day, today's pick,
/// or the cat: the first there is. `WidgetSnapshot` decides, and this draws it.
struct VisitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShelf.kind, provider: VisitProvider()) { entry in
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

struct VisitProvider: TimelineProvider {
    func placeholder(in context: Context) -> VisitEntry { VisitEntry(date: .now, content: .cat) }

    func getSnapshot(in context: Context, completion: @escaping (VisitEntry) -> Void) {
        completion(entries()[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VisitEntry>) -> Void) {
        let entries = entries()
        // The app says when there is news. Until then every change is known already.
        completion(Timeline(entries: entries, policy: .never))
    }

    /// Never empty: the first one is what shows now.
    private func entries() -> [VisitEntry] {
        let shelf = WidgetShelf(), now = Date.now
        return (shelf?.read() ?? WidgetSnapshot()).turns(from: now, calendar: .autoupdatingCurrent).map { turn in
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
