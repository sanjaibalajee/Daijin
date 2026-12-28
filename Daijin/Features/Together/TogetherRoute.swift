import DaijinCore
import SwiftUI

/// The pages of Together. Each is a sheet of its own, so it opens the same way
/// from the feed, the map, a place, a visit and a notice.
enum TogetherRoute: Hashable, Identifiable {
    case plan(SharedPlan.ID)
    /// Making a plan, or changing one.
    case newPlan(PlanStart)
    case note(LeftNote.ID)
    /// Leaving one, for a friend already chosen when it starts on their page.
    case newNote(TogetherPlace, for: SocialProfile.ID? = nil)
    /// What was said about a visit. Under the user's own it is one thread for each friend.
    case replies(SharedVisit.ID, with: SocialProfile?)
    /// Choosing the user's own four.
    case favourites

    var id: Self { self }

    /// What a line of Activity is about. `nil` for a paw, a wish, one that came
    /// true and a new friend, which lead to a visit or a person.
    init?(_ activity: SocialActivity) {
        switch activity.kind {
        case .planAsked, .planSettled, .planCancelled, .planAnswered, .planLine:
            guard let plan = activity.plan else { return nil }
            self = .plan(plan.id)
        case .noteLeft, .noteThanked:
            guard let note = activity.note else { return nil }
            self = .note(note.id)
        case .reply:
            guard let visit = activity.visit else { return nil }
            self = .replies(visit.id, with: activity.profile)
        case .paw, .want, .went, .friend:
            return nil
        }
    }
}

/// What a plan starts with: whoever and wherever the user was looking at.
struct PlanStart: Hashable {
    var friends: [SocialProfile.ID] = []
    var spots: [TogetherPlace] = []
    /// One of the user's own that is still ahead, to change it.
    var plan: SharedPlan.ID?
}

extension View {
    /// Opens a page of Together over this one.
    func togetherSheet(_ page: Binding<TogetherRoute?>) -> some View {
        sheet(item: page) { TogetherSheet(page: $0) }
    }

    /// The way out of a sheet, at its top.
    func hasClose(_ action: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark", action: action).accessibilityIdentifier("together-close")
            }
        }
    }
}

private struct TogetherSheet: View {
    var page: TogetherRoute
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            switch page {
            case .plan(let id): PlanPage(id: id)
            case .newPlan(let start): PlanFlow(start: start)
            case .note(let id): NotePage(id: id)
            case .newNote(let spot, let friend): NewNotePage(spot: spot, chosen: friend)
            case .replies(let visit, let person): RepliesPage(visitID: visit, person: person)
            case .favourites: FavouritesEditor()
            }
        }
        // From here the user went to the map, or to a friend's page.
        .onChange(of: app.placeToShow) { _, place in if place != nil { dismiss() } }
        .onChange(of: app.social.asked) { _, ask in if ask != nil { dismiss() } }
        .onChange(of: app.social.phase) { _, phase in if phase != .ready { dismiss() } }
        .presentsProblems()
    }
}

extension AppModel {
    /// How plans are put into words, by the time of the ledger on screen.
    var planWords: PlanWords { PlanWords(now: social.clock, calendar: calendar) }

    /// The photos of a place the user can already see: their own, then what
    /// friends shared, each newest first. Never with an amount.
    func photos(of spot: TogetherPlace) async -> [ViewedPhoto] {
        let shared = SharedSpot(spot), facts = social.facts(shared)
        var all: [ViewedPhoto] = []
        if let journal, let places = try? await journal.places(), let visits = try? await journal.visits() {
            let here = Set(places.filter { spot.isSame(as: $0) }.map(\.id))
            all = visits.filter { visit in !visit.isDeleted && visit.placeID.map(here.contains) == true }
                .sorted { $0.startedAt > $1.startedAt }
                .compactMap { visit in
                    visit.moment.map { ViewedPhoto(id: visit.id, moment: $0, place: facts.name, time: visit.shownStart, note: visit.note, area: facts.area) }
                }
        }
        if let place = social.keepable(shared) { all += viewed(await social.friendVisits(at: place)) }
        return all
    }
}

/// When photos of a place have to be looked for again.
struct PhotosKey: Equatable {
    var spots: [TogetherPlace]
    var journal: Int
    var friends: Int
    /// Apple's answers bring names, and with them places friends have been to.
    var answers: Int

    init(_ spots: [TogetherPlace], _ app: AppModel) {
        self.spots = spots
        journal = app.journalRevision
        friends = app.social.revision
        answers = app.social.appleAnswers.count
    }
}
