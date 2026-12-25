import DaijinCore
import SwiftUI

/// The look before keeping: the photo, where it is, what was had, and the two
/// things to do. Nothing has been saved or sent when this shows.
struct LookStage: View {
    @Bindable var session: CaptureSession
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isWriting: Bool

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The largest text needs the room, so the photo steps back.
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.medium) {
                        photo.frame(maxWidth: 220).frame(maxWidth: .infinity)
                        details
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.small)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                // The photo takes what the words leave, and gives way to the keyboard.
                VStack(alignment: .leading, spacing: Space.row) {
                    photo
                        .frame(minHeight: 120)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(-1)
                    details
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.small)
                .padding(.bottom, Space.medium)
            }
        }
        .frame(maxWidth: 640)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .sheet(isPresented: $session.isSearching) { CapturePlaceSearch(session: session) }
        .accessibilityAction(.escape) { session.retake() }
    }

    @ViewBuilder
    private var photo: some View {
        if let image = session.image {
            CapturedPhoto(image: image, place: session.place?.name)
                .onTapGesture { isWriting = false }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: typeSize.isAccessibilitySize ? Space.medium : Space.row) {
            whereItIs
            noteField
            if !session.usual.isEmpty { chips }
            if session.showsBillLine {
                // Said once, at the first photo ever.
                Text("A bill in the photo shows the amount.")
                    .type(.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("bill-line")
            }
        }
    }

    // MARK: - Where

    @ViewBuilder
    private var whereItIs: some View {
        if let place = session.place {
            known(place)
        } else if session.isFinding {
            HStack(spacing: Space.small) {
                ProgressView()
                Text("Finding the place").type(.sub)
            }
            .frame(minHeight: Row.target)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("place-finding")
        } else {
            unknown
        }
    }

    /// As a visit reads everywhere: the place and the time, then the area and
    /// the amount last.
    private func known(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
            line {
                Button { session.isSearching = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                        Text(place.name).fontWeight(.semibold).foregroundStyle(.white).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place.name)
                .accessibilityHint("Changes the place")
                .accessibilityIdentifier("look-place")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let time = session.takenAt {
                    Text(time.formatted(date: .omitted, time: .shortened)).type(.sub).fixedSize()
                }
            }
            let facts = [place.neighbourhood, session.amount].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
            if !facts.isEmpty {
                Text(facts).type(.sub).monospacedDigit().accessibilityIdentifier("look-facts")
            }
        }
        .frame(minHeight: Row.target)
    }

    /// Up to three places it may be, and search for every other one.
    private var unknown: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Text("Where is this?").fontWeight(.semibold).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let amount = session.amount { Text(amount).type(.sub).monospacedDigit() }
            }
            .padding(.bottom, Space.half)
            ForEach(session.choices) { place in
                Button { session.choose(place) } label: {
                    PlaceRow(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("place-choice")
            }
            Button { session.isSearching = true } label: {
                PlaceRow(symbol: "magnifyingglass", name: "Search", detail: nil)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("place-search")
        }
    }

    // MARK: - What you had

    private var noteField: some View {
        TextField("What did you have?", text: $session.note, prompt: Text("What did you have?").foregroundStyle(Color.secondaryInk))
            .focused($isWriting)
            .submitLabel(.done)
            .onSubmit { isWriting = false }
            .foregroundStyle(.white)
            .padding(.horizontal, Space.medium)
            .frame(minHeight: Row.target)
            .background(Color.surfaceRaised, in: .capsule)
            .onChange(of: session.note) { _, note in
                // One line, as it stands under the photo afterwards.
                if note.count > 80 { session.note = String(note.prefix(80)) }
            }
            .accessibilityIdentifier("look-note")
    }

    /// What was had here before. One row of them, never a wall.
    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(session.usual, id: \.self) { dish in
                    let isOn = session.has(dish)
                    Button { session.toggle(dish) } label: {
                        HStack(spacing: Space.half) {
                            // Never by its fill alone.
                            if isOn { Image(systemName: "checkmark").font(TextRole.stamp.font) }
                            Text(dish).font(TextRole.sub.font)
                        }
                        .lineLimit(1)
                        .foregroundStyle(isOn ? Color.black : Color.white)
                        .padding(.horizontal, Space.row)
                        .frame(minHeight: 34)
                        .background(isOn ? Color.white : Color.clear, in: .capsule)
                        .overlay { Capsule().strokeBorder(Color.secondaryInk.opacity(isOn ? 0 : 0.6)) }
                        .frame(minHeight: Row.target)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dish)
                    .accessibilityValue(isOn ? "Added" : "")
                    .accessibilityIdentifier("look-chip")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    // MARK: - Keep and Retake

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.small))
        return layout {
            if !typeSize.isAccessibilitySize { retake }
            Button { Task { await session.keep() } } label: {
                ZStack {
                    WideLabel("Keep").opacity(session.isKeeping ? 0 : 1)
                    if session.isKeeping { ProgressView().tint(.black) }
                }
            }
            .prominentAction(.white, ink: .black)
            .buttonBorderShape(.capsule)
            .disabled(session.isKeeping)
            .accessibilityIdentifier("keep")
            if typeSize.isAccessibilitySize { retake }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }

    private var retake: some View {
        Button { session.retake() } label: {
            Text("Retake")
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, Space.large)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .disabled(session.isKeeping)
        .accessibilityIdentifier("retake")
    }
}

/// One line: what kind of place, its name, and where.
struct PlaceRow: View {
    var symbol: String
    var name: String
    var detail: String?
    var isBusy = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.medium) {
            IconSlot(symbol)
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
            line {
                Text(name).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).multilineTextAlignment(.leading).layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if isBusy {
                    ProgressView()
                } else if let detail, !detail.isEmpty {
                    Text(detail).type(.sub).lineLimit(1)
                }
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.small : 0)
        .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Search for the place of a photo: the user's own places first, then starter
/// places by name, then what Apple suggests among places to eat and drink.
struct CapturePlaceSearch: View {
    var session: CaptureSession
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSearching = true
    @State private var own: [Place] = []
    @State private var apple = AppleSearch()
    @State private var resolving: AppleSearch.Suggestion.ID?

    var body: some View {
        NavigationStack {
            Page {
                group("Your places", ownShown)
                if !query.isEmpty {
                    group("Places", starters)
                    appleGroup
                }
            }
            .overlay {
                if isEmpty {
                    Text(query.isEmpty ? "Type a name" : "No places found")
                        .foregroundStyle(Color.secondaryInk)
                        .accessibilityIdentifier("capture-search-empty")
                }
            }
            .navigationTitle("Where is this?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("capture-search-close")
                }
            }
            .searchable(text: $text, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cafés, restaurants, bars")
            .autocorrectionDisabled()
        }
        .presentationDetents([.large])
        .onChange(of: query) { apple.suggest(query, in: session.city) }
        .task { own = (try? await app.openJournal().store(for: session.kind).places()) ?? [] }
    }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var ownShown: [Place] {
        query.isEmpty ? own : own.filter { $0.name.localizedStandardContains(query) || ($0.neighbourhood ?? "").localizedStandardContains(query) }
    }

    /// Starter places by name, this city's first, without the user's own.
    private var starters: [Place] {
        guard query.count >= 2 else { return [] }
        let known = Set(own.map(\.id)), city = session.city
        return app.catalogue.places
            .filter { !known.contains($0.placeID) && $0.name.localizedStandardContains(query) }
            .sorted { ($0.city == city ? 0 : 1, $0.name) < ($1.city == city ? 0 : 1, $1.name) }
            .prefix(30)
            .map { $0.place(now: .now) }
    }

    private var suggestions: [AppleSearch.Suggestion] {
        let listed = Set((ownShown + starters).map { $0.name.lowercased() })
        return apple.suggestions.filter { !listed.contains($0.title.lowercased()) }
    }

    private var isEmpty: Bool {
        query.isEmpty ? own.isEmpty : ownShown.isEmpty && starters.isEmpty && suggestions.isEmpty && !apple.isAsking
    }

    @ViewBuilder
    private func group(_ title: String, _ places: [Place]) -> some View {
        if !places.isEmpty {
            heading(title)
            ForEach(places) { place in
                Button { session.choose(place) } label: {
                    PlaceRow(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("capture-search-result")
            }
        }
    }

    @ViewBuilder
    private var appleGroup: some View {
        if !suggestions.isEmpty {
            heading("Apple Maps")
            ForEach(suggestions) { suggestion in
                Button { Task { await pick(suggestion) } } label: {
                    PlaceRow(symbol: "mappin", name: suggestion.title, detail: suggestion.subtitle, isBusy: resolving == suggestion.id)
                }
                .buttonStyle(PressableStyle())
                .disabled(resolving != nil)
                .accessibilityIdentifier("capture-search-suggestion")
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            .padding(.bottom, Space.half)
            .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
    }

    /// Asks Apple where the suggestion is. Only its identifier and the name as
    /// shown here go on; keeping the visit puts the user's own spot with them.
    private func pick(_ suggestion: AppleSearch.Suggestion) async {
        resolving = suggestion.id
        defer { resolving = nil }
        guard let found = await apple.place(for: suggestion, in: session.city) else { return }
        session.choose(found)
    }
}
