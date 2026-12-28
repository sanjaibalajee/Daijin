import DaijinCore
import SwiftUI

/// Making a plan, which then turns into the plan's own page: whoever was asked
/// is on it from the first moment, and their answer comes in there.
struct PlanFlow: View {
    var start: PlanStart
    @Environment(\.dismiss) private var dismiss
    @State private var made: SharedPlan.ID?

    var body: some View {
        ZStack {
            if let made {
                PlanPage(id: made).fades()
            } else {
                PlanComposer(start: start) { id in
                    if start.plan == nil { made = id } else { dismiss() }
                }
                .fades()
            }
        }
        .motion(Motion.move, value: made)
    }
}

/// One friend, one place and a near time are there from the start, and one
/// button asks. More friends, places and times are underneath for whoever wants them.
private struct PlanComposer: View {
    var start: PlanStart
    var onSaved: (SharedPlan.ID) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var id = PlanDraft(startsAt: .now, options: [], people: []).id
    /// `nil` until the page knows what it starts with.
    @State private var startsAt: Date?
    @State private var friends: [SocialProfile.ID] = []
    @State private var options: [SharedPlan.Option] = []
    /// The plan as it was, when one is being changed.
    @State private var before: PlanDraft?
    /// It was settled, so the page starts with the one place that was chosen.
    /// Any change to where or when opens it again.
    @State private var settled: SharedPlan.Option.ID?
    /// Everyone to choose from. Those the plan starts with stand first, and stay there.
    @State private var everyone: [SocialProfile] = []
    @State private var ideas: [PlanIdea] = []
    @State private var face: ViewedPhoto?
    @State private var isTiming = false
    @State private var isPlacing = false
    @State private var isSearching = false
    /// The town of the first place, or the user's, for the search.
    @State private var here: Surroundings?
    /// Once the user set a time or a place, nothing sets it for them.
    @State private var hasSetTime = false
    @State private var hasSetPlace = false
    @State private var isSending = false
    @State private var asks = 0

    private static let fewIdeas = 4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                if let startsAt {
                    heading(startsAt)
                    FriendCircles(friends: everyone, chosen: $friends, most: SharedPlan.mostFriends)
                    VStack(alignment: .leading, spacing: 0) {
                        time(startsAt)
                        places
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .motion(Motion.move, value: options.map(\.id))
            .motion(Motion.move, value: [isTiming, isPlacing])
            .motion(Motion.fade, value: ideas)
        }
        .pageGround()
        .navigationTitle(start.plan == nil ? "Make a plan" : "Change the plan")
        .navigationBarTitleDisplayMode(.inline)
        // The meal and its day are the heading.
        .toolbar(removing: .title)
        .hasClose { dismiss() }
        .bottomAction {
            VStack(spacing: Space.small) {
                // Before the tap, for those who said yes already.
                if asksAgain { Text("Everyone is asked again").type(.sub).fades().accessibilityIdentifier("plan-asks-again") }
                WideButton(asking, isBusy: isSending) { save() }
                    .disabled(!canAsk)
                    .accessibilityIdentifier("plan-ask")
            }
            .motion(Motion.fade, value: asksAgain)
        }
        .sheet(isPresented: $isSearching) {
            PlacePicker(title: "Where", purpose: .look, city: here?.city, town: here?.town) { add(TogetherPlace($0)) }
        }
        .sensoryFeedback(Haptic.saved, trigger: asks)
        .onAppear { begin() }
        .task(id: friends) { await findIdeas() }
        .task(id: PhotosKey(options.prefix(1).map(\.spot), app)) {
            let found = if let first = options.first { await app.photos(of: first.spot).first } else { ViewedPhoto?.none }
            if !Task.isCancelled { withAnimation(Motion.fade) { face = found } }
        }
        .task(id: (options.map(\.spot) + ideas.map(\.spot)).compactMap(\.applePlaceID)) {
            for spot in options.map(\.spot) + ideas.map(\.spot) { await app.social.lookUp(spot.applePlaceID) }
        }
    }

    // MARK: - What it says

    private func heading(_ startsAt: Date) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.medium)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.medium))
        return layout {
            if let first = options.first {
                PlaceFace(moment: face?.moment, facts: facts(first.spot)).frame(width: 96).id(first.id).fades()
            }
            VStack(alignment: .leading, spacing: Space.half) {
                Text(app.planWords.title(startsAt))
                    .type(.display)
                    .contentTransition(.opacity)
                    .shrinksToFit(.display, lines: 2)
                    .motion(Motion.fade, value: startsAt)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("plan-title")
                if !options.isEmpty {
                    let all = options.map { PlanWords.Spot(name: facts($0.spot).name) }
                    Text(app.planWords.places(all)).fontWeight(.semibold).contentTransition(.opacity).accessibilityIdentifier("plan-where")
                    if options.count == 1 { Facts([facts(options[0].spot).area]).type(.sub) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func facts(_ spot: TogetherPlace) -> SpotFacts { app.social.facts(SharedSpot(spot)) }

    private var names: [String] { friends.compactMap { id in everyone.first { $0.id == id }?.firstName } }

    /// What the button does, or what is still missing.
    private var asking: String {
        if friends.isEmpty { return "Choose a friend" }
        if options.isEmpty { return "Choose a place" }
        guard before != nil else { return PlanWords.ask(names) }
        return asksAgain ? "Ask again" : "Save"
    }

    /// Another time or a new place is another question to everyone, and so is
    /// any other place for a settled plan. The server asks by the same rule.
    private var asksAgain: Bool {
        guard let before else { return false }
        if before.startsAt != startsAt { return true }
        if settled != nil { return hasOtherPlaces }
        return options.contains { option in !before.options.contains { $0.spot.isSame(as: option.spot) } }
    }

    /// Not the places the page started with.
    private var hasOtherPlaces: Bool {
        guard let before else { return false }
        return options.map(\.id) != (settled.map { [$0] } ?? before.options.map(\.id))
    }

    // MARK: - When

    @ViewBuilder
    private func time(_ startsAt: Date) -> some View {
        let now = app.social.clock, calendar = app.calendar
        UnfoldingRow(symbol: "clock", title: app.planWords.moment(startsAt), isOpen: $isTiming)
            .accessibilityIdentifier("plan-when")
        if isTiming {
            let day = calendar.startOfDay(for: startsAt)
            VStack(alignment: .leading, spacing: 0) {
                ChoiceLine(
                    choices: PlanTimes.days(now: now, calendar: calendar).map { .init(value: $0.date, name: $0.name) }, chosen: day, identifier: "plan-day"
                ) { set(PlanTimes.moved(startsAt, to: $0, now: now, calendar: calendar)) }
                ChoiceLine(
                    choices: Meal.allCases.map { .init(value: $0, name: $0.name, isOffered: PlanTimes.time(of: $0, on: day, now: now, calendar: calendar) != nil) },
                    chosen: Meal.allCases.first { calendar.dateComponents([.hour, .minute], from: startsAt) == DateComponents(hour: $0.hour, minute: 0) },
                    identifier: "plan-meal"
                ) { meal in
                    if let time = PlanTimes.time(of: meal, on: day, now: now, calendar: calendar) { set(time) }
                }
                let chosen = Binding { startsAt } set: { set($0) }
                DatePicker("Day", selection: chosen, in: PlanTimes.range(now: now), displayedComponents: .date)
                    .frame(minHeight: Row.height)
                    .accessibilityIdentifier("plan-date")
                DatePicker("Time", selection: chosen, in: PlanTimes.range(now: now), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .clipped()
                    .accessibilityIdentifier("plan-time")
            }
            .fades()
        }
    }

    private func set(_ time: Date) {
        hasSetTime = true
        startsAt = time
    }

    // MARK: - Where

    @ViewBuilder
    private var places: some View {
        // One place is said above already.
        if options.count > 1 {
            ForEach(options) { option in
                let facts = facts(option.spot)
                HStack(spacing: 0) {
                    PlaceLine(symbol: facts.category.symbol, name: facts.name, detail: facts.area)
                    Button("Remove \(facts.name)", systemImage: "xmark") { remove(option) }
                        .labelStyle(.iconOnly)
                        .font(TextRole.stamp.font)
                        .foregroundStyle(Color.secondaryInk)
                        .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("plan-remove-place")
                }
                .fades()
            }
        }
        if options.count < SharedPlan.mostPlaces {
            if !options.isEmpty {
                UnfoldingRow(symbol: "plus", title: "Another place", isOpen: $isPlacing).accessibilityIdentifier("plan-another")
            }
            if isPlacing || options.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(offered) { idea in
                        let facts = facts(idea.spot)
                        Button { add(idea.spot) } label: {
                            PlaceLine(
                                symbol: facts.category.symbol, name: facts.name, detail: PlanWords.why(idea.reason, idea.friends.map(\.firstName)), isStacked: true
                            )
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Adds it to the plan")
                        .accessibilityIdentifier("plan-idea")
                    }
                    Button { isSearching = true } label: { ActionRow(symbol: "magnifyingglass", title: "Search") }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("plan-search")
                }
                .fades()
            }
        }
    }

    private var offered: [PlanIdea] {
        ideas.filter { idea in !options.contains { $0.spot.isSame(as: idea.spot) } }.prefix(Self.fewIdeas).map(\.self)
    }

    private func add(_ spot: TogetherPlace) {
        guard options.count < SharedPlan.mostPlaces, !options.contains(where: { $0.spot.isSame(as: spot) }) else { return }
        hasSetPlace = true
        isPlacing = false
        options.append(.init(spot: spot))
        if options.count == 1 { followPlace() }
    }

    private func remove(_ option: SharedPlan.Option) {
        hasSetPlace = true
        options.removeAll { $0.id == option.id }
    }

    /// Coffee for a café, dinner for a restaurant, until the user says when.
    private func followPlace() {
        guard !hasSetTime, before == nil, let first = options.first else { return }
        startsAt = PlanTimes.suggested(for: Meal(for: facts(first.spot).category), now: app.social.clock, calendar: app.calendar)
    }

    // MARK: - Starting and asking

    private func begin() {
        guard startsAt == nil else { return }
        let social = app.social
        if let id = start.plan {
            // Over or called off meanwhile: there is nothing left to change.
            guard let plan = social.plan(id), let draft = social.draft(of: plan) else { return dismiss() }
            self.id = draft.id
            before = draft
            friends = draft.people
            settled = plan.settled?.id
            options = settled.map { chosen in draft.options.filter { $0.id == chosen } } ?? draft.options
            startsAt = draft.startsAt
        } else {
            friends = start.friends.filter { id in social.friends.contains { $0.id == id } }
            options = start.spots.prefix(SharedPlan.mostPlaces).map { .init(spot: $0) }
            startsAt = PlanTimes.suggested(for: .dinner, now: social.clock, calendar: app.calendar)
            followPlace()
            if friends.isEmpty { friends = likely }
        }
        everyone = social.friends.filter { friends.contains($0.id) } + social.shownFriends.filter { !friends.contains($0.id) }
    }

    /// From a place: whoever wants to go there too, or the only friend there is.
    private var likely: [SocialProfile.ID] {
        let social = app.social
        if let spot = options.first?.spot, let want = social.sharedWants.first(where: { spot.isSame(as: $0.place) }) { return want.friends.map(\.id) }
        return social.shownFriends.count == 1 ? social.shownFriends.map(\.id) : []
    }

    private func findIdeas() async {
        if here == nil { here = await surroundings() }
        guard !friends.isEmpty else { return ideas = [] }
        let found = await app.social.planIdeas(for: friends.filter { id in everyone.contains { $0.id == id } }, near: options.first?.spot)
        guard !Task.isCancelled else { return }
        ideas = found
        // From a friend's page there is no place yet: the best one stands there.
        if options.isEmpty, !hasSetPlace, before == nil, let best = found.first {
            options = [.init(spot: best.spot)]
            followPlace()
        }
    }

    private func surroundings() async -> Surroundings? {
        await app.loadAtlas()
        if let spot = options.first?.spot.coordinate { return Surroundings(at: spot, atlas: app.atlas) }
        return await app.surroundings()
    }

    private var draft: PlanDraft? {
        guard let startsAt else { return nil }
        // A settled plan with its time and place as they were stays settled, so all its places go along.
        let isKept = settled != nil && !hasOtherPlaces && before?.startsAt == startsAt
        var draft = PlanDraft(id: id, startsAt: startsAt, options: isKept ? before?.options ?? options : options, people: friends)
        // Whom the user put on here is asked again if they had left. The rest are only kept.
        if let before { draft.again = friends.filter { !before.people.contains($0) } }
        return draft
    }

    private var canAsk: Bool {
        guard let draft, draft.isComplete(now: app.social.clock) else { return false }
        guard let before else { return true }
        return draft.startsAt != before.startsAt || draft.options != before.options || draft.people != before.people
    }

    private func save() {
        guard let draft, canAsk, !isSending else { return }
        isSending = true
        Task {
            let isMade = await app.social.save(draft).isKept
            isSending = false
            guard isMade else { return }
            asks += 1
            onSaved(draft.id)
            // Now there is something to be reminded of. The sample never reminds.
            if !app.isDemo { await SystemQuestion.during { await app.social.keeper.askToRemind(calendar: app.calendar) } }
        }
    }
}
