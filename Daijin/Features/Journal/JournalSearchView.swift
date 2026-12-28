import DaijinCore
import SwiftUI

/// Finds visits by what was had, the place, the area, who was there or the
/// month. Before a word is typed it offers the people, places and months there are,
/// and what the user has written most.
struct JournalSearchView: View {
    @Environment(AppModel.self) private var app
    @State private var typed: String
    @State private var search: JournalSearch?
    /// What was written most, worked out with the search.
    @State private var dishes: [Dish] = []
    @State private var starters: [Starter] = []
    /// The newest photo of each.
    @State private var pictures: [Dish.ID: JournalRow] = [:]
    @State private var hasFailed = false
    /// Counts questions. Only the last one may answer.
    @State private var turn = 0
    @State private var result: Result?
    @State private var viewing: PhotoViewing?
    @State private var sharing: VisitRef?
    @FocusState private var isWriting: Bool
    @Namespace private var photos

    /// Opens a visit's page.
    private let open: (Visit.ID) -> Void

    init(_ words: String = "", open: @escaping (Visit.ID) -> Void) {
        _typed = State(initialValue: words)
        self.open = open
    }

    /// What one question found, and what those visits came to.
    private struct Result: Equatable {
        var found: JournalSearch.Found
        var payments: [Visit.ID: VisitPayment] = [:]
        var spent: String?
    }

    /// Something to look for with one tap: who was there, where, or a month.
    private struct Starter: Identifiable, Equatable {
        var words: String
        var symbol: String
        var tint: Tint
        var id: String { symbol + words }
    }

    private struct Question: Equatable {
        var typed: String
        var journal: Int
        var ledger: Int
        var isReady: Bool
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let result { found(result) } else if typed.isEmpty { usual }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .scrollDismissesKeyboard(.immediately)
        .pageGround()
        .overlay {
            if let result, result.found.rows.isEmpty {
                CatNote("Nothing found", .magnifier).accessibilityIdentifier("search-empty")
            } else if search != nil, typed.isEmpty, dishes.isEmpty, starters.isEmpty {
                CatNote("Look for a dish, a place or a month", CatMotion.Clip.search).accessibilityIdentifier("search-start")
            }
        }
        .showsFailure($hasFailed, isBlank: search == nil) { await load() }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Dish, place, person or month")
        .searchFocused($isWriting)
        .autocorrectionDisabled()
        .photoViewer($viewing, in: photos)
        .shareVisitSheet($sharing)
        .task(id: app.journalRevision) { await load() }
        .task(id: Question(typed: typed, journal: app.journalRevision, ledger: app.revision, isReady: search != nil)) { await ask() }
    }

    // MARK: - Before typing

    @ViewBuilder
    private var usual: some View {
        if !starters.isEmpty {
            WrappingRow(spacing: Space.small) {
                ForEach(starters) { starter in
                    Button {
                        typed = starter.words
                        isWriting = false
                    } label: {
                        Label(starter.words, systemImage: starter.symbol).lineLimit(1)
                    }
                    .buttonStyle(.quietCapsule(starter.tint))
                    .padding(.vertical, Space.half)
                    .accessibilityHint("Looks for it")
                    .accessibilityIdentifier("search-starter")
                }
            }
            .padding(.bottom, Space.medium)
        }
        ForEach(dishes) { dish in
            Button {
                typed = dish.name
                isWriting = false
            } label: {
                HStack(spacing: Space.medium) {
                    // The dish as it last looked.
                    Group {
                        if let row = pictures[dish.id], let moment = row.visit.moment {
                            MomentPhoto(moment: moment, place: row.placeName, radius: Radius.thumbnail)
                        } else {
                            IconSlot("fork.knife", tint: .honey)
                        }
                    }
                    .frame(width: 42, height: 56)
                    FigureRow(name: dish.name, figure: "\(dish.visitCount)")
                }
                .padding(.vertical, Space.half)
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(dish.name), \(Counted.visits(dish.visitCount))")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("search-dish")
        }
    }

    // MARK: - What was found

    @ViewBuilder
    private func found(_ result: Result) -> some View {
        let rows = result.found.rows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.found.title).type(.title).fixedSize(horizontal: false, vertical: true)
                Facts([
                    Counted.visits(rows.count), result.found.placeCount == 0 ? nil : Counted.places(result.found.placeCount),
                    app.showsAmountsOutsideMoney ? result.spent : nil,
                ])
                .type(.sub)
            }
            .padding(.vertical, Space.small)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("search-found")
            PhotoGrid(photos: rows.viewed(app.showsAmountsOutsideMoney ? result.payments : [:]), viewing: $viewing, namespace: photos) { photo in
                // A link does nothing inside a menu.
                Button("Open the visit", systemImage: "text.below.photo") { open(photo.id) }
                if rows.contains(where: { $0.id == photo.id && $0.place != nil }) {
                    Button("Share a picture", systemImage: "square.and.arrow.up") { sharing = VisitRef(id: photo.id) }
                }
            }
            .padding(.top, Space.small)
            ForEach(rows.filter { $0.visit.moment == nil }) { row in
                VisitCell(row: row, payment: result.payments[row.id], namespace: photos) {}
                    .padding(.top, Space.row)
            }
        }
    }

    // MARK: - Doing

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            await app.loadAtlas()
            let records = try await journal.records()
            let ready = try await journal.search(catalogue: app.catalogue, atlas: app.atlas, calendar: app.calendar, records: records)
            let people = try await journal.companions()
            let written = await Self.usual(in: ready)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            search = ready
            starters = starters(people: people, records: records)
            dishes = written.map(\.dish)
            pictures = Dictionary(uniqueKeysWithValues: written.compactMap { usual in usual.row.map { (usual.dish.id, $0) } })
            // Asked again, with the visits as they are now.
            await ask()
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The journal", isBlank: search == nil)
        }
    }

    /// Three of each: who was there most, where most often, and the last months.
    private func starters(people: [CompanionSummary], records: JournalRecords) -> [Starter] {
        let counts = Dictionary(records.visits.compactMap(\.placeID).map { ($0, 1) }, uniquingKeysWith: +)
        let often = records.places.filter { counts[$0.id, default: 0] > 1 }.sorted { counts[$0.id, default: 0] > counts[$1.id, default: 0] }
        return people.prefix(3).map { Starter(words: $0.name, symbol: "person", tint: .rose) }
            + often.prefix(3).map { Starter(words: $0.name, symbol: $0.category.symbol, tint: $0.category.tint) }
            + records.months(calendar: app.calendar).prefix(3).map {
                Starter(words: SpendingPeriod(.month, containing: $0.start, calendar: app.calendar).title, symbol: "calendar", tint: .sea)
            }
    }

    private func ask() async {
        guard let search else { return }
        turn += 1
        let turn = turn
        let found = await Self.find(typed, in: search)
        guard !Task.isCancelled, self.turn == turn else { return }
        guard let found else { return result = nil }
        guard let ledger = app.store else { return }
        do {
            // The journal names the visits; what they came to is the ledger's to say.
            let payments = try await ledger.visitPayments(for: found.visitIDs)
            let spent = try await ledger.visitSpending(for: found.visitIDs)
            guard !Task.isCancelled, self.turn == turn, ledger.kind == app.ledger else { return }
            result = Result(found: found, payments: payments, spent: spent.besideAPhoto)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, self.turn == turn else { return }
            result = Result(found: found)
            app.problem = "The payments of these visits couldn’t be read. \(AppModel.tryAgain)"
        }
    }

    /// Away from the keyboard: thousands of visits must never hold up a letter.
    @concurrent
    private nonisolated static func find(_ typed: String, in search: JournalSearch) async -> JournalSearch.Found? { search.find(typed) }

    @concurrent
    private nonisolated static func usual(in search: JournalSearch) async -> [(dish: Dish, row: JournalRow?)] {
        search.usual().map { ($0, search.find($0.name)?.rows.first { $0.visit.moment != nil }) }
    }
}
