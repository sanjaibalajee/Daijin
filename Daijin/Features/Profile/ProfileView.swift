import DaijinCore
import SwiftUI

/// The profile, from the map: where the user is at home, how much of it they
/// have seen, the stamps they hold and where they want to go, who sees
/// amounts, and Settings as it is.
struct ProfileView: View {
    /// The city the map is on, for a journal that has no visits yet.
    var city: City
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var counts: Counts?
    #if DEBUG
    @State private var debugPage: String?
    #endif

    private struct Counts: Equatable {
        var city: City
        var places = 0
        var visits = 0
        var stamps = 0
        var saved = 0
    }

    var body: some View {
        NavigationStack {
            Page {
                header
                // The way to the account on the Friends tab, for whoever has one.
                if !app.social.handle.isEmpty {
                    Button {
                        dismiss()
                        app.social.wantsAccount = true
                        app.tab = .friends
                    } label: {
                        FigureRow(name: "Friends", figure: "@\(app.social.handle)", icon: "person.2")
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile-friends")
                }
                NavigationLink {
                    StampsView { dismiss() }
                } label: {
                    FigureRow(name: "Stamps", figure: counts.map { "\($0.stamps)" } ?? "", icon: "pawprint")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-stamps")
                NavigationLink {
                    WantToGoView { dismiss() }
                } label: {
                    FigureRow(name: "Want to go", figure: counts.map { "\($0.saved)" } ?? "", icon: "bookmark")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-saved")
                FigureRow(name: "Amounts", figure: "Only you", icon: "lock")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("profile-amounts")
                Gap()
                SettingsRows { dismiss() }
            }
            .ledgerDestinations()
            .navigationTitle(app.isDemo ? "Sample profile" : "Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: app.journalRevision) { await load() }
            #if DEBUG
            .navigationDestination(item: $debugPage) { page in
                if page == "stamps" { StampsView { dismiss() } } else { WantToGoView { dismiss() } }
            }
            .onAppear {
                guard !JournalDebug.isProfileSpent else { return }
                JournalDebug.isProfileSpent = true
                debugPage = JournalDebug.profilePage
            }
            #endif
        }
        .presentsProblems()
    }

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
                let home = (counts?.city ?? city).name
                Text(name.isEmpty ? home : name).type(.title)
                Facts(name.isEmpty ? summary : [home] + summary).type(.sub)
            }
        }
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile-header")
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
            let stamps = Stamp.stamps(from: try await journal.visits())
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            counts = Counts(
                city: last?.place.city ?? city,
                places: pins.count { $0.visitCount > 0 },
                visits: pins.reduce(0) { $0 + $1.visitCount },
                stamps: stamps.count,
                saved: pins.count { $0.isSaved }
            )
        } catch {
            // The header then says nothing about counts, and Settings still works.
        }
    }
}
