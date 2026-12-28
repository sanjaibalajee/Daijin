import DaijinCore
import SwiftUI

/// The profile, from the map: where the user is at home, how much of it they
/// have seen and by neighbourhood, the stamps they hold and where they want to
/// go, the way to Friends, and one to Settings.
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
    @State private var openTown: Town.ID?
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
        var stamps = 0
        /// People named at a visit.
        var company = 0
        var saved = 0
        /// Areas of the city the user has been to.
        var areas = 0
        /// Towns they have been to, home among them.
        var towns: [TownStampRow.Stop] = []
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
                        Button { page = .favourites } label: { opening(FigureRow(name: "Favourites", figure: "\(app.social.favourites.count)", icon: "heart")) }
                            .buttonStyle(PressableStyle())
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("profile-favourites")
                    }
                }
                // Home alone is no journey.
                if let towns = counts?.towns, towns.count > 1 {
                    TownStampRow(towns: towns) { openTown = $0 }.padding(.vertical, Space.small).fades()
                }
                NavigationLink {
                    NeighbourhoodsView(city: counts?.city ?? city) { dismiss() }
                } label: {
                    FigureRow(name: "Neighbourhoods", figure: counts.map { "\($0.areas)" } ?? "", icon: "map")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-areas")
                NavigationLink {
                    CitiesView { dismiss() }
                } label: {
                    FigureRow(name: "Cities", figure: counts.map { "\($0.towns.count)" } ?? "", icon: "suitcase")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-cities")
                NavigationLink {
                    stamps
                } label: {
                    FigureRow(name: "Stamps", figure: counts.map { "\($0.stamps)" } ?? "", icon: "pawprint")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-stamps")
                // Only once somebody was there.
                if let counts, counts.company > 0 {
                    NavigationLink {
                        CompanionsView { dismiss() }
                    } label: {
                        FigureRow(name: "With", figure: "\(counts.company)", icon: CompanyRow.symbol)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile-with")
                }
                NavigationLink {
                    saved
                } label: {
                    FigureRow(name: "Want to go", figure: counts.map { "\($0.saved)" } ?? "", icon: "bookmark")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-saved")
                // Said, and nothing to press: gray and smaller than the rows above.
                HStack(spacing: Space.medium) {
                    IconSlot("lock")
                    Text("Amounts are only for you")
                }
                .type(.sub)
                .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Amounts, Only you")
                .accessibilityIdentifier("profile-amounts")
                Gap()
                // By value, as the pages inside it are: opened by its view, Settings came a
                // second time on top of the first page chosen in it.
                NavigationLink(value: Route.settings) {
                    FigureRow(name: "Settings", figure: "", icon: "gearshape")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-settings")
                if !typeSize.isAccessibilitySize {
                    CatMotion(.sleep).frame(width: 104).frame(maxWidth: .infinity).padding(.vertical, Space.large).accessibilityHidden(true)
                }
            }
            .ledgerDestinations()
            .navigationDestination(for: Route.self) { _ in SettingsPage { dismiss() } }
            .navigationTitle(app.isDemo ? "Sample profile" : "Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let counts, counts.places >= Guide.least || counts.saved > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu("Share", systemImage: "square.and.arrow.up") {
                            if counts.places >= Guide.least {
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: app.journalRevision) { await load() }
            .togetherSheet($page)
            .navigationDestination(item: $openTown) { TownView(id: $0) { dismiss() } }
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
        .presentsProblems()
    }

    private var stamps: some View {
        StampsView { dismiss() }
    }

    private var guide: some View {
        GuidePicker(city: counts?.city ?? city)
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
            opening(FigureRow(name: "Friends", figure: figure, icon: "person.2"))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile-friends")
    }

    /// With the arrow the links on the page have, for a row that is a button.
    private func opening(_ row: FigureRow) -> some View {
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

    private var header: some View {
        HStack(spacing: Space.medium) {
            // The name friends know the user by. Without friends there is none, and the city stands for it.
            let name = app.social.displayName
            if name.isEmpty {
                Image(systemName: "person")
                    .type(.title)
                    .fontWeight(.light)
                    .foregroundStyle(Color.secondaryInk)
                    .frame(width: 64, height: 64)
                    .background(Color.surfaceRaised, in: .circle)
                    .accessibilityHidden(true)
            } else {
                PersonMark(name, picture: app.social.picture, side: 64)
            }
            VStack(alignment: .leading, spacing: 2) {
                let home = homeTown?.name ?? (counts?.city ?? city).name
                Text(name.isEmpty ? home : name).type(.title)
                Facts(name.isEmpty ? summary : [home] + summary).type(.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            let pins = try await journal.mapPins()
            let last = try await journal.lastVisit(asOf: app.now)
            // A stamp is worked out from the visits, never stored.
            let visits = try await journal.visits()
            let stamps = Stamp.stamps(from: visits).count + SeasonStamp.stamps(from: visits, places: try await journal.places()).count
            let company = try await journal.companions().count
            await app.loadCatalogue()
            let travels = try await app.travels()
            // A trip doesn't move them: away from both cities it is the town they live in.
            let homeTown = last?.place.city?.town ?? travels.homes.first ?? town ?? city.town
            let home = homeTown.city ?? city
            let areas = try await journal.neighbourhoods(of: home, catalogue: app.catalogue)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            counts = Counts(
                city: home,
                town: homeTown.city == nil ? homeTown : nil,
                places: pins.count { $0.visitCount > 0 },
                visits: pins.reduce(0) { $0 + $1.visitCount },
                stamps: stamps,
                company: company,
                saved: pins.count { $0.isSaved },
                areas: areas.count { $0.name != nil && $0.visitedCount > 0 },
                towns: travels.towns.map {
                    .init(id: $0.id, name: $0.town.name, facts: [$0.visitCount == 1 ? "1 visit" : "\($0.visitCount) visits"])
                }
            )
        } catch {
            // The header then says nothing about counts, and Settings still works.
        }
    }
}
