import DaijinCore
import SwiftUI

/// The controls that float on the map: the city top left, search and profile
/// top right, locate and capture bottom right, and above the tab bar the week,
/// or the capture strip while a payment waits for its photo.
struct MapChrome: View {
    @Bindable var map: MapModel
    var locate: () -> Void
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?

    /// The capture button, the largest control on the map.
    static let captureSide: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            top
            Spacer(minLength: Space.medium)
            // A place's sheet takes the bottom of the screen.
            if map.sheet != .place, map.sheet != .round {
                bottom.fades()
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.small)
        // Controls on a map stay the size of a bar's: beyond this they would
        // cover it. Held down, each shows itself large.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .motion(Motion.fade, value: map.sheet == .place || map.sheet == .round)
        .motion(Motion.fade, value: TogetherStrip.Content(app)?.page)
        // Here and not on the strip, which goes once its note is read.
        .togetherSheet($page)
    }

    // MARK: - Top

    private var top: some View {
        GlassGroup {
            HStack(spacing: Space.small) {
                cityMenu
                Spacer(minLength: 0)
                GlassCircle("Search", symbol: "magnifyingglass") { map.open(.search) }
                    .isOrigin(.search)
                    .accessibilityIdentifier("map-search")
                GlassCircle("Profile", symbol: "person") { map.open(.profile) }
                    .isOrigin(.profile)
                    .accessibilityIdentifier("map-profile")
            }
        }
    }

    private var cityMenu: some View {
        Menu {
            Picker("City", selection: Binding { map.area } set: { map.choose($0) }) {
                ForEach(City.allCases) { Text($0.name).tag(MapModel.Area.city($0)) }
                // Wherever else they have been, the newest first. The one the map stands over is always there.
                ForEach(map.towns.prefix(12)) { Text($0.name).tag(MapModel.Area.town($0)) }
                if let town = map.town, !map.towns.prefix(12).contains(town) { Text(town.name).tag(MapModel.Area.town(town)) }
            }
            if map.offersFriends {
                Section {
                    Toggle("Friends", systemImage: "person.2", isOn: Binding { map.showsFriends } set: { map.showFriends($0) })
                        .accessibilityHint("Shows places only your friends have been to")
                        .accessibilityIdentifier("map-friends")
                }
            }
        } label: {
            HStack(spacing: Space.half) {
                Text(map.name).fontWeight(.semibold)
                // Every screen of the sample says so.
                if app.isDemo { Text("Sample").foregroundStyle(Color.secondaryInk) }
                Image(systemName: "chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
            }
            .lineLimit(1)
            // Never cut short, and on the narrowest iPhone never over the buttons beside it.
            .minimumScaleFactor(0.75)
            .padding(.horizontal, Space.medium)
            .frame(minHeight: Row.target)
            .contentShape(.capsule)
            .floatingSurface(isInteractive: true)
        }
        .menuOrder(.fixed)
        .layoutPriority(1)
        .accessibilityShowsLargeContentViewer { Text(map.name) }
        .accessibilityLabel(app.isDemo ? "City, \(map.name), sample data" : "City, \(map.name)")
        .accessibilityIdentifier("map-city")
    }

    // MARK: - Bottom

    private var bottom: some View {
        HStack(alignment: .bottom, spacing: Space.medium) {
            VStack(alignment: .leading, spacing: Space.small) {
                // On top, so the cat that looks over it covers no other strip.
                if let window = app.capture.strip { CaptureStrip(window: window).fades() }
                // One thing at a time: a note that opened or today's plan goes before the round.
                if map.awaitsFirstVisit, app.capture.strip == nil {
                    FirstPhotoStrip().fades()
                } else if let together = TogetherStrip.Content(app) {
                    TogetherStrip(content: together) { page = together.page }.id(together.page).fades()
                } else if !app.round.stops.isEmpty {
                    RoundStrip(stops: app.round.stops) { map.beginRound() }.fades()
                }
                // A payment's half hour takes the week's place while it runs.
                if app.capture.strip == nil, let week = map.week {
                    WeekStrip(week: week) { app.tab = .journal }.fades()
                }
            }
            // In line with the middle of the capture button.
            .padding(.bottom, (Self.captureSide - Row.target) / 2)
            Spacer(minLength: 0)
            VStack(spacing: Space.row) {
                GlassCircle("Show where I am", symbol: map.isOnUser ? "location.fill" : "location", action: locate)
                    .accessibilityIdentifier("map-locate")
                Button { app.startCapture() } label: {
                    Image(systemName: "camera")
                        .type(.title)
                        .fontWeight(.regular)
                        .frame(width: Self.captureSide - 14, height: Self.captureSide - 14)
                }
                .prominentAction(.persimmon, ink: .onAccent)
                .buttonBorderShape(.circle)
                .isOrigin(.capture)
                .accessibilityShowsLargeContentViewer { Label("Take a photo", systemImage: "camera") }
                .accessibilityLabel("Take a photo")
                .accessibilityIdentifier("capture")
            }
        }
        .motion(Motion.fade, value: map.week)
        .motion(Motion.fade, value: app.round.stops)
        .motion(Motion.fade, value: app.capture.strip?.sourceItemID)
    }
}

/// "This week · 5 places · ₹3,240". Opens the journal.
private struct WeekStrip: View {
    var week: MapModel.Week
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            // With money still awaiting there is more to say than room: the week then goes without its name.
            ViewThatFits(in: .horizontal) {
                line(isNamed: true)
                if week.spent.awaiting.minorUnits > 0 { line(isNamed: false) }
                line(isNamed: true).minimumScaleFactor(0.8)
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .padding(.horizontal, Space.medium)
            .frame(minHeight: Row.target)
            .contentShape(.capsule)
            .floatingSurface(isInteractive: true)
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Text(spoken) }
        .accessibilityLabel(spoken)
        .accessibilityHint("Opens Journal")
        .accessibilityIdentifier("week-strip")
    }

    private func line(isNamed: Bool) -> some View {
        HStack(spacing: 0) {
            if isNamed { Text("This week").fontWeight(.semibold) }
            Text(((isNamed ? [""] : []) + [places] + figures).joined(separator: " · "))
                .foregroundStyle(Color.secondaryInk)
                .monospacedDigit()
        }
    }

    private var places: String { week.places == 1 ? "1 place" : "\(week.places) places" }

    /// What was spent, and what the bank hasn't confirmed yet, as on Money.
    private var figures: [String] {
        let spent = week.spent
        return [
            spent.confirmed.minorUnits > 0 ? spent.confirmed.wholeRupees : nil,
            spent.awaiting.minorUnits > 0 ? "\(spent.awaiting.wholeRupees) awaiting" : nil,
        ].compactMap(\.self)
    }

    private var spoken: String { (["This week", places] + figures).joined(separator: ", ") }
}

/// A round control on glass, 44 points across.
struct GlassCircle: View {
    var name: String
    var symbol: String
    var action: () -> Void

    init(_ name: String, symbol: String, action: @escaping () -> Void) {
        self.name = name
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .type(.body)
                .swapsSymbol(symbol)
                .frame(width: Row.target, height: Row.target)
                .contentShape(.circle)
                .floatingSurface(in: .circle, isInteractive: true)
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Label(name, systemImage: symbol) }
        .accessibilityLabel(name)
    }
}

/// Lets neighbouring glass controls share one sheet of glass, where there is glass.
struct GlassGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: Space.small) { content }
        } else {
            content
        }
    }
}
