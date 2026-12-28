import DaijinCore
import SwiftUI

/// The profile, from the map or the Journal: a passport with the user's name, home and
/// counts, the stamps they hold, the towns they have been to, who was with them, where
/// they want to go, the way to Friends, and one to Settings.
struct ProfileView: View {
    /// The city the map is on, for a journal that has no visits yet.
    var city: City
    /// The same where the map is over a town that is neither.
    var town: Town?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var counts: Counts?
    @State private var page: TogetherRoute?
    @State private var isMakingGuide = false
    @State private var isSendingWanted = false
    #if DEBUG
    @State private var debugPage: String?
    @State private var debugPerson: Companion.ID?
    #endif

    private struct Counts: Equatable {
        var city: City
        /// Where they live when that is neither city, so there is no list of places to offer.
        var town: Town?
        var places = 0
        var visits = 0
        /// Newest first.
        var stamps: [HeldStamp] = []
        /// People named at a visit, most often first.
        var company: [CompanionSummary] = []
        var saved = 0
        /// Towns they have been to, home among them.
        var towns = 0
        /// Some town has enough places for one.
        var canMakeGuide = false
    }

    private enum Route: Hashable { case settings }

    var body: some View {
        NavigationStack {
            Page {
                if app.social.handle.isEmpty {
                    header.accessibilityIdentifier("profile-header")
                    // Only where there is somebody to be friends with.
                    if app.social.isOffered, app.social.phase == .signedOut || app.social.phase == .unfinished {
                        friends("Join") { app.tab = .friends }
                    }
                } else {
                    // The user as friends know them: their page as friends see it, where it is changed too.
                    NavigationLink { OwnPersonView { dismiss() } } label: { header }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .accessibilityHint("Shows your page as friends see it")
                        .accessibilityIdentifier("profile-header")
                    friends("\(app.social.friends.count)") { openAccount() }
                    if app.social.phase == .ready {
                        Button { page = .favourites } label: { opening(row("Favourites", "\(app.social.favourites.count)", "heart", .rose)) }
                            .buttonStyle(PressableStyle())
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("profile-favourites")
                    }
                }
                NavigationLink {
                    stamps
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        row("Stamps", "\(counts?.stamps.count ?? 0)", "pawprint", .persimmon)
                        if let newest = counts?.stamps.prefix(5), !newest.isEmpty {
                            HStack(spacing: Space.small) {
                                ForEach(newest) { InkStamp(art: $0.art, width: 64).rotationEffect(.degrees($0.turn)) }
                                // As many as fill the row, and fewer keep their size.
                                ForEach(newest.count..<5, id: \.self) { _ in Color.clear.frame(maxWidth: 64, maxHeight: 1) }
                            }
                            .padding(.bottom, Space.row)
                            .fades()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-stamps")
                NavigationLink {
                    CitiesView { dismiss() }
                } label: {
                    row("Cities and trips", counts.map { "\($0.towns)" } ?? "", "suitcase", .sea)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-cities")
                NavigationLink {
                    saved
                } label: {
                    row("Want to go", counts.map { "\($0.saved)" } ?? "", "bookmark", .leaf)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-saved")
                // Only once somebody was there.
                if let company = counts?.company, !company.isEmpty {
                    NavigationLink {
                        CompanionsView { dismiss() }
                    } label: {
                        HStack(spacing: Space.small) {
                            row("People you went with", "", CompanyRow.symbol, .rose)
                            if !typeSize.isAccessibilitySize {
                                HStack(spacing: -Space.small) {
                                    ForEach(company.prefix(3)) { PersonMark($0.name, side: 28) }
                                }
                                .accessibilityHidden(true)
                            }
                            Text("\(company.count)").monospacedDigit().foregroundStyle(Color.secondaryInk)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile-with")
                }
                if !typeSize.isAccessibilitySize {
                    CatMotion(.sleep).frame(width: 104).frame(maxWidth: .infinity).padding(.vertical, Space.large).accessibilityHidden(true)
                }
            }
            .ledgerDestinations()
            .navigationDestination(for: Route.self) { _ in SettingsPage { dismiss() } }
            .navigationTitle(app.isDemo ? "Sample profile" : "Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let counts, counts.canMakeGuide || counts.saved > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu("Share", systemImage: "square.and.arrow.up") {
                            if counts.canMakeGuide {
                                Button("Make a guide", systemImage: "map") { isMakingGuide = true }.accessibilityIdentifier("profile-guide")
                            }
                            if counts.saved > 0 {
                                Button("Send “Want to go”", systemImage: "text.alignleft") { isSendingWanted = true }
                                    .accessibilityIdentifier("profile-send-saved")
                            }
                        }
                        .accessibilityIdentifier("profile-share")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // By value, as the pages inside it are: opened by its view, Settings came a
                    // second time on top of the first page chosen in it.
                    NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("profile-settings")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: app.journalRevision) { await load() }
            .togetherSheet($page)
            .navigationDestination(isPresented: $isMakingGuide) { guide }
            .sheet(isPresented: $isSendingWanted) { SendWantedView() }
            #if DEBUG
            .navigationDestination(item: $debugPage) { page in
                switch page {
                case "stamps": stamps
                case "guide", "guide-picture": guide
                case "send": SendWantedView()
                case "areas":
                    if let name = JournalDebug.area {
                        NeighbourhoodPage(area: AreaRef(city: city, name: name)) { showPlace($0) }
                    } else {
                        NeighbourhoodsView(city: counts?.city ?? city) { dismiss() }
                    }
                case "with":
                    if let person = debugPerson { CompanionView(id: person) { dismiss() } } else { CompanionsView { dismiss() } }
                case _ where TravelDebug.pages.contains(page): TravelDebugPage(page: page) { dismiss() }
                default: saved
                }
            }
            .task {
                guard !JournalDebug.isProfileSpent else { return }
                JournalDebug.isProfileSpent = true
                if let name = JournalDebug.person, let everyone = try? await app.journal?.companions() {
                    debugPerson = everyone.first { Companion.isSame($0.name, name) }?.id
                }
                debugPage = JournalDebug.profilePage
            }
            #endif
        }
        // A place taken off "Want to go" is put back here.
        .visitUndoBar()
        .presentsProblems()
    }

    private var stamps: some View {
        StampsView { dismiss() }
    }

    private var guide: some View {
        GuidePicker(home: homeTown ?? (counts?.city ?? city).town)
    }

    private var saved: some View {
        WantToGoView(city: homeTown == nil ? counts?.city ?? city : nil) { dismiss() }
    }

    private var homeTown: Town? { counts.map(\.town) ?? town }

    private func friends(_ figure: String, action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            action()
        } label: {
            opening(row("Friends", figure, "person.2", .iris))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile-friends")
    }

    /// A line of the page, its symbol in a color of its own.
    private func row(_ name: String, _ figure: String, _ symbol: String, _ tint: Tint) -> some View {
        HStack(spacing: Space.medium) {
            IconSlot(symbol, tint: tint)
            FigureRow(name: name, figure: figure)
        }
    }

    /// With the arrow the links on the page have, for a row that is a button.
    private func opening(_ row: some View) -> some View {
        HStack(spacing: Space.small) {
            row
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    private func openAccount() {
        dismiss()
        app.social.wantsAccount = true
        app.tab = .friends
    }

    #if DEBUG
    private func showPlace(_ id: Place.ID) {
        dismiss()
        app.showPlace(id)
    }
    #endif

    /// The passport: the user, their home and their counts on a cover in their town's ink.
    private var header: some View {
        let home = homeTown ?? (counts?.city ?? city).town, art = StampArt(home.id), cover = RoundedRectangle(cornerRadius: Radius.photo, style: .continuous)
        return HStack(spacing: Space.medium) {
            // The name friends know the user by. Without friends there is none, and the city stands for it.
            let name = app.social.displayName
            if !name.isEmpty { PersonMark(name, picture: app.social.picture, side: 64) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? home.name : name).type(.title)
                Facts(name.isEmpty ? summary : [home.name] + summary).font(TextRole.sub.font)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(art.ink.ink)
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.large)
        .frame(minHeight: 128)
        .background(alignment: .trailing) {
            // Pressed into the cover, half off its edge.
            art.image.resizable().scaledToFit().foregroundStyle(art.ink.ink.opacity(0.2))
                .frame(width: 148).rotationEffect(.degrees(-12)).offset(x: 24, y: 10)
        }
        .background(art.ink.color.gradient)
        .clipShape(cover)
        .sheen(in: cover, strength: 0.8)
        .shadow(color: art.ink.color.opacity(0.25), radius: 12, y: 6)
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
    }

    /// "12 places · 25 visits"
    private var summary: [String] {
        guard let counts, counts.visits > 0 else { return ["No visits yet"] }
        let places = counts.places == 1 ? "1 place" : "\(counts.places) places"
        let visits = counts.visits == 1 ? "1 visit" : "\(counts.visits) visits"
        return [places, visits]
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let records = try await journal.records()
            let last = try await journal.lastVisit(asOf: app.clock)
            let travels = try await app.travels(records: records)
            // Worked out from the visits, never stored.
            let stamps = try await journal.heldStamps(travels: travels, calendar: app.calendar, records: records)
            let company = try await journal.companions(), saved = try await journal.savedPlaces()
            // The home they named or picked. Without one a trip doesn't move them: away from both
            // cities it is the town they seem to live in.
            let isNamed = !app.isDemo && !app.homeTowns.isEmpty
            let homeTown = (isNamed ? nil : last?.place.city?.town) ?? travels.homes.first ?? town ?? city.town
            let guides = GuideTown.all(of: try await journal.guidePlaces(atlas: app.atlas, records: records))
            let placed = records.visits.compactMap(\.placeID)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            withAnimation(counts == nil ? Motion.fade : nil) {
                counts = Counts(
                    city: homeTown.city ?? city,
                    town: homeTown.city == nil ? homeTown : nil,
                    places: Set(placed).count,
                    visits: placed.count,
                    stamps: stamps,
                    company: company,
                    saved: saved.count,
                    towns: travels.towns.count,
                    canMakeGuide: !guides.isEmpty
                )
            }
        } catch is CancellationError {
            return
        } catch {
            // The page still leads everywhere, without its counts.
            _ = app.couldNotLoad("Your counts", isBlank: false)
        }
    }
}
