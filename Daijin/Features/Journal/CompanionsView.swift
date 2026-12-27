import DaijinCore
import SwiftUI

/// Everybody the user has named at a visit, most often first.
struct CompanionsView: View {
    /// Closes the profile, before another tab shows a place or a visit.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var people: [CompanionSummary]?
    @State private var hasFailed = false

    var body: some View {
        Page {
            ForEach(people ?? []) { person in
                NavigationLink {
                    CompanionView(id: person.id, close: close)
                } label: {
                    HStack(spacing: Space.medium) {
                        PersonMark(person.name)
                        FigureRow(name: person.name, figure: "\(person.visitCount)")
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(person.name), \(Counted.visits(person.visitCount))")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("companion")
            }
        }
        .overlay {
            if people?.isEmpty == true { CatNote("Nobody here now", .friendsEmpty, width: 220).accessibilityIdentifier("companions-empty") }
        }
        .showsFailure($hasFailed, isBlank: people == nil) { await load() }
        .navigationTitle("People you went with")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.journalRevision) { await load() }
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let found = try await journal.companions()
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            withAnimation(people == nil ? nil : Motion.gentle(Motion.move)) { people = found }
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The names", isBlank: people == nil)
        }
    }
}

/// Someone who was there: since when, the photos together, and the places.
struct CompanionView: View {
    var id: Companion.ID
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var page: CompanionPage?
    @State private var payments: [Visit.ID: VisitPayment] = [:]
    @State private var hasFailed = false
    /// Everybody else, to make one of two names.
    @State private var others: [CompanionSummary] = []
    @State private var viewing: PhotoViewing?
    @State private var isRenaming = false
    @State private var name = ""
    @State private var isForgetting = false
    /// Who this one is about to become.
    @State private var merging: CompanionSummary?
    @State private var isMerging = false
    @State private var isLeaving = false
    @State private var isSharing = false
    @Namespace private var photos

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let page {
                    heading(page)
                    PhotoGrid(photos: page.rows.viewed(app.showsAmountsOutsideMoney ? payments : [:]), viewing: $viewing, namespace: photos) { photo in
                        Button("Open the visit", systemImage: "text.below.photo") { open(photo.id) }
                    }
                    .padding(.vertical, Space.medium)
                    ForEach(page.places, id: \.place.id) { item in
                        Button {
                            close()
                            app.showPlace(item.place.id)
                        } label: {
                            HStack(spacing: Space.medium) {
                                IconSlot(item.place.category.symbol, tint: item.place.category.tint)
                                FigureRow(name: item.place.name, figure: "\(item.visitCount)")
                            }
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.place.name), \(Counted.visits(item.visitCount))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Shows the place on the map")
                        .accessibilityIdentifier("companion-place")
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .pageGround()
        .showsFailure($hasFailed, isBlank: page == nil) { await load() }
        .navigationTitle(page?.companion.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // The name is the heading.
        .toolbar(removing: .title)
        .toolbar {
            if let page {
                if !CompanyShareView.moments(of: page).isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Share", systemImage: "square.and.arrow.up") { isSharing = true }
                            .accessibilityHint("Makes a picture of the two of you to send")
                            .accessibilityIdentifier("companion-share")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
        }
        .sheet(isPresented: $isSharing) { if let page { CompanyShareView(page: page) } }
        .photoViewer($viewing, in: photos)
        .alert("Name", isPresented: $isRenaming) {
            TextField("Name", text: $name).textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Save") { rename() }
        }
        .confirmationDialog(
            "Are \(page?.companion.name ?? "") and \(merging?.name ?? "") one person?", isPresented: $isMerging, titleVisibility: .visible, presenting: merging
        ) { other in
            Button("Make them one, \(other.name)", role: .destructive) { leave { await app.mergeCompanion(id, into: other.id) } }
        } message: { other in
            Text("Every visit goes to \(other.name). This can’t be undone.")
        }
        .confirmationDialog("Forget \(page?.companion.name ?? "")?", isPresented: $isForgetting, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { leave { await app.forgetCompanion(id) } }
        } message: {
            Text("The name goes from every visit. The visits stay.")
        }
        .task(id: app.journalRevision) { await load() }
    }

    private func heading(_ page: CompanionPage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(page.companion.name).type(.display).shrinksToFit(.display, lines: 2)
            Facts([Counted.visits(page.rows.count), (page.rows.last?.visit.shownStart).map { "since \($0.formatted(.dateTime.month(.wide).year()))" }]).type(.sub)
        }
        .padding(.top, Space.small)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("companion-heading")
    }

    private var menu: some View {
        Menu {
            Button("Rename", systemImage: "pencil") {
                name = page?.companion.name ?? ""
                isRenaming = true
            }
            if !others.isEmpty {
                Menu("Same person as", systemImage: "person.2") {
                    ForEach(others) { other in
                        Button(other.name) { ask(toMergeInto: other) }
                    }
                }
            }
            Button("Forget", systemImage: "trash", role: .destructive) { isForgetting = true }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("companion-more")
    }

    // MARK: - Doing

    private func load() async {
        guard !isLeaving, let journal = app.journal, let ledger = app.store else { return }
        do {
            guard let found = try await journal.companionPage(id), !found.rows.isEmpty else {
                // Their last visit was deleted, or the name forgotten elsewhere.
                if !isLeaving, !Task.isCancelled {
                    isLeaving = true
                    dismiss()
                }
                return
            }
            let paid = try await ledger.visitPayments(for: found.rows.map(\.id))
            let everyone = try await journal.companions()
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            payments = paid
            others = everyone.filter { $0.id != id }
            withAnimation(page == nil ? nil : Motion.gentle(Motion.move)) { page = found }
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("These visits", isBlank: page == nil)
        }
    }

    private func rename() {
        guard Companion.tidy(name) != nil else { return }
        // Somebody has that name already: then the two may be one.
        if let other = others.first(where: { Companion.isSame($0.name, name) }) { return ask(toMergeInto: other) }
        Task { await app.renameCompanion(id, to: name) }
    }

    private func ask(toMergeInto other: CompanionSummary) {
        merging = other
        // Once the menu or the alert is off the screen, or the question never comes.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            isMerging = true
        }
    }

    /// Nobody is left to show here once it is done.
    private func leave(_ change: @escaping () async -> Bool) {
        isLeaving = true
        Task {
            if await change() { dismiss() } else { isLeaving = false }
        }
    }

    private func open(_ visit: Visit.ID) {
        close()
        app.visitToShow = visit
        app.tab = .journal
    }
}
