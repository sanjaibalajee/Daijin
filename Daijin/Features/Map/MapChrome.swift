import DaijinCore
import SwiftUI

/// The controls that float on the map: the city top left, search and profile
/// top right, under them the kinds of pin to look for, locate and capture bottom
/// right, and above the tab bar the one thing that matters now.
struct MapChrome: View {
    @Bindable var map: MapModel
    var locate: () -> Void
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The capture button, the largest control on the map.
    static let captureSide: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            top
            // A place's sheet takes the bottom of the screen, and the map above it is for the place.
            if !isCovered, map.filters.count > 1 { FilterRow(map: map).padding(.top, Space.small).fades() }
            Spacer(minLength: Space.medium)
            if !isCovered { bottom.fades() }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.small)
        // Controls on a map stay the size of a bar's: beyond this they would
        // cover it. Held down, each shows itself large.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .motion(Motion.fade, value: isCovered)
        .motion(Motion.fade, value: map.filters)
        // Here and not on the strip, which goes once its note is read.
        .togetherSheet($page)
    }

    private var isCovered: Bool { map.sheet == .place || map.sheet == .round }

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
            Button("Another town…", systemImage: "magnifyingglass") { map.open(.town) }.accessibilityIdentifier("map-town")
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
            NowCard(items: NowItem.all(app, map: map), beginRound: map.beginRound) { page = $0 }
                // In line with the middle of the capture button.
                .padding(.bottom, (Self.captureSide - Row.target) / 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { map.footHeight = $0 }
            Spacer(minLength: 0)
            GlassGroup {
                VStack(spacing: Space.row) {
                    GlassCircle(map.isSeeking ? "Looking for you" : "Show where I am", symbol: map.isOnUser ? "location.fill" : "location", action: locate)
                        .symbolEffect(.pulse, options: .repeating, isActive: map.isSeeking && !reduceMotion)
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
        }
    }
}

extension Color {
    /// The second voice on glass over a map, where the page's gray is too faint to read.
    static let onGlass = Color.primary.opacity(0.8)
}

// MARK: - What matters now

/// One thing the map has to say. The order is how much it matters.
private enum NowItem: Identifiable {
    /// A payment waits for its photo.
    case photo(CaptureWindow)
    /// A note that opened, or today's plan.
    case together(TogetherStrip.Content)
    /// How it starts, before anything else there is to look at.
    case firstPhoto
    /// The reminder is on, and nothing tells Daijin of a payment.
    case hearing
    case round([DailyRound.Stop])
    case week(MapModel.Week)

    var id: String {
        switch self {
        case .photo: "photo"
        case .together(let content): "together.\(content.page)"
        case .firstPhoto: "first"
        case .hearing: "hearing"
        case .round: "round"
        case .week: "week"
        }
    }

    static func all(_ app: AppModel, map: MapModel) -> [NowItem] {
        var all: [NowItem] = []
        if let window = app.capture.strip { all.append(.photo(window)) }
        if let content = TogetherStrip.Content(app) { all.append(.together(content)) }
        if map.awaitsFirstVisit { all.append(.firstPhoto) }
        if app.capture.saysSourceIsMissing { all.append(.hearing) }
        if !app.round.stops.isEmpty { all.append(.round(app.round.stops)) }
        if let week = map.week { all.append(.week(week)) }
        return all
    }
}

/// The one card at the foot of the map. What else there is waits behind it: a
/// finger drawn sideways brings the next, and the dots say how many there are.
private struct NowCard: View {
    var items: [NowItem]
    var beginRound: () -> Void
    var open: (TogetherRoute) -> Void
    @Environment(AppModel.self) private var app
    /// The one the user went on to. Something new that matters more takes its place.
    @State private var turned: String?
    @State private var turns = 0
    @Namespace private var glass

    private var index: Int { items.firstIndex { $0.id == turned } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            GlassGroup {
                if items.indices.contains(index) {
                    card(items[index])
                        .flows("now", in: glass)
                        .id(items[index].id)
                        .fades()
                }
            }
            if items.count > 1 { dots.padding(.leading, Space.medium) }
        }
        .gesture(SidewaysPan(ended: { way in if abs(way) > 24 { turn(way < 0 ? 1 : -1) } }))
        .motion(Motion.move, value: items.map(\.id))
        .motion(Motion.move, value: turned)
        .onChange(of: items.first?.id) { turned = nil }
        .sensoryFeedback(Haptic.selection, trigger: turns)
    }

    @ViewBuilder
    private func card(_ item: NowItem) -> some View {
        switch item {
        case .photo(let window): CaptureStrip(window: window)
        case .together(let content): TogetherStrip(content: content) { open(content.page) }
        case .firstPhoto: FirstPhotoStrip()
        case .hearing: HearingStrip()
        case .round(let stops): RoundStrip(stops: stops, open: beginRound)
        case .week(let week): WeekStrip(week: week) { app.tab = .journal }
        }
    }

    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(items.indices, id: \.self) { place in
                Circle().fill(Color.primary.opacity(place == index ? 0.9 : 0.35)).frame(width: 5, height: 5)
            }
        }
        // Readable on a road, a park and the sea.
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(Color.ground.opacity(0.7), in: .capsule)
        .accessibilityElement()
        .accessibilityLabel("Card \(index + 1) of \(items.count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: turn(1)
            case .decrement: turn(-1)
            default: break
            }
        }
        .accessibilityIdentifier("now-dots")
    }

    private func turn(_ step: Int) {
        guard items.count > 1 else { return }
        turned = items[(index + step + items.count) % items.count].id
        turns += 1
    }
}

/// "This week · 5 places · 2 new". Opens the journal. What was spent is Money's to say.
private struct WeekStrip: View {
    var week: MapModel.Week
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 0) {
                Text("This week").fontWeight(.semibold)
                Text(" · " + figures.joined(separator: " · "))
                    .foregroundStyle(Color.onGlass)
                    .monospacedDigit()
                    .rollsDigits(week)
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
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

    private var figures: [String] { [week.places == 1 ? "1 place" : "\(week.places) places", week.new > 0 ? "\(week.new) new" : nil].compactMap(\.self) }
    private var spoken: String { (["This week"] + figures).joined(separator: ", ") }
}

// MARK: - Kinds of pin

/// The kinds of pin there are, in their own colors. One at a time is looked for,
/// and the same tap shows everything again.
private struct FilterRow: View {
    var map: MapModel

    var body: some View {
        ScrollView(.horizontal) {
            GlassGroup {
                HStack(spacing: Space.small) {
                    ForEach(map.filters) { chip($0) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        // From edge to edge, so that a chip leaves the screen and isn't cut off beside it.
        .padding(.horizontal, -Space.page)
        .frame(height: Row.target)
    }

    private func chip(_ filter: MapFilter) -> some View {
        let isOn = map.filter == filter
        return Button { map.toggle(filter) } label: {
            HStack(spacing: 6) {
                Image(systemName: filter.symbol).font(TextRole.stamp.font).foregroundStyle(filter.tint.color)
                Text(filter.name).fontWeight(isOn ? .semibold : .medium)
                // Not by its color alone, and it says how to get everything back.
                if isOn { Image(systemName: "xmark").font(TextRole.stamp.font).foregroundStyle(Color.onGlass) }
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .padding(.horizontal, Space.row)
            .frame(height: 36)
            .floatingSurface(isInteractive: true, tint: isOn ? filter.tint : nil)
            .frame(minHeight: Row.target)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .motion(Motion.quick, value: isOn)
        .accessibilityShowsLargeContentViewer { Label(filter.name, systemImage: filter.symbol) }
        .accessibilityLabel(filter.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(isOn ? "Shows every place again" : "Shows only these on the map")
        .accessibilityIdentifier("filter-\(filter.rawValue)")
    }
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
