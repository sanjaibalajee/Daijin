import DaijinCore
import SwiftUI

/// A visit by its identifier, for a sheet.
struct VisitRef: Identifiable, Hashable {
    var id: Visit.ID
}

extension View {
    /// Opens a visit's page as a sheet, from anywhere outside the Journal.
    func visitSheet(_ visit: Binding<VisitRef?>) -> some View {
        sheet(item: visit) { ref in
            NavigationStack { VisitPage(visitID: ref.id, isSheet: true) }
        }
    }
}

/// One visit: its photo, where and when, what you had and the payment behind
/// it, then its place and who sees it. All of it can be changed, and the visit
/// deleted.
struct VisitPage: View {
    var visitID: Visit.ID
    /// In a sheet of its own, which then needs a way out.
    var isSheet = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: Loaded?
    @State private var note = ""
    /// As the time is set, until the journal has it.
    @State private var time: Date?
    @State private var isLeaving = false
    @State private var isRemovingPhoto = false
    @State private var sheet: Sheet?
    @State private var viewing: PhotoViewing?
    @FocusState private var isWriting: Bool
    @Namespace private var photos

    #if DEBUG
    @State private var isSharing: VisitRef?
    #endif

    private enum Sheet: String, Identifiable {
        case payment, place, editPlace
        var id: Self { self }
    }

    /// What one read of the two files found. Replaced as a whole.
    private struct Loaded: Equatable {
        var visit: Visit
        var place: Place?
        /// What was had here most often, as chips.
        var usual: [String] = []
        /// Who was there, and everybody who ever was.
        var company: [String] = []
        var knownCompany: [String] = []
        var payment: VisitPayment?
        /// The shop's name on that payment.
        var paidAt: String?
    }

    private struct LoadKey: Equatable {
        var journal: Int
        var ledger: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let loaded {
                    if let moment = loaded.visit.moment {
                        photo(moment, loaded).fades()
                    } else if loaded.visit.canStillBePhotographed(on: app.now, calendar: app.calendar) {
                        Button { takePhoto() } label: { ActionRow(symbol: "camera", title: "Take a photo") }
                            .buttonStyle(PressableStyle())
                            .accessibilityHint("Adds a photo to this visit, today only")
                            .accessibilityIdentifier("visit-take-photo")
                            .fades()
                    }
                    headline(loaded)
                    SharingLine(visit: loaded.visit) { if isSheet { dismiss() } }
                    what(loaded)
                    CompanyRow(names: company(loaded), known: loaded.knownCompany).frame(minHeight: Row.height)
                    payment(loaded)
                    SameTableSection(visit: loaded.visit, place: loaded.place)
                    RepliesSection(visit: loaded.visit.id)
                    settings(loaded)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .clearsBar()
        .background(Color.ground)
        #if DEBUG
        .defaultScrollAnchor(JournalDebug.startsAtEnd ? .bottom : .top)
        #endif
        // One visit and nothing else: the tabs come back with the Journal.
        .toolbarVisibility(.hidden, for: .tabBar)
        .navigationTitle(loaded?.place?.name ?? "Visit")
        .navigationBarTitleDisplayMode(.inline)
        // The place is the headline.
        .toolbar(removing: .title)
        .toolbar {
            if let visit = loaded?.visit, let moment = visit.moment { ToolbarItem(placement: .topBarTrailing) { photoMenu(visit, moment) } }
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("visit-done")
                }
            }
        }
        .task(id: LoadKey(journal: app.journalRevision, ledger: app.revision)) { await load() }
        .photoViewer($viewing, in: photos)
        #if DEBUG
        .shareVisitSheet($isSharing)
        #endif
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .payment: PaymentPicker(visitID: visitID, current: loaded?.payment?.entryID)
            case .place:
                PlacePicker(title: "Place", city: loaded?.place?.city, spot: loaded?.visit.moment?.coordinate, startsTyping: false) { place in
                    Task { await app.setPlace(place, for: visitID) }
                }
            case .editPlace: if let place = loaded?.place { EditPlaceSheet(place: place) }
            }
        }
        // From its photo the user went to the map, or to a friend's page.
        .onChange(of: app.placeToShow) { _, place in if isSheet, place != nil { dismiss() } }
        .onChange(of: app.social.asked) { _, ask in if isSheet, ask != nil { dismiss() } }
        .onChange(of: isWriting) { _, writing in if !writing { saveNote() } }
        .onChange(of: note) { _, text in tidy(text) }
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveNote() } }
        .onDisappear {
            saveNote()
            saveTime()
        }
        // A wheel passes many times on its way to one.
        .task(id: time) {
            guard time != nil else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            saveTime()
        }
        // An alert, because a dialog hangs from the page and its words would lie on the photo.
        .alert("Remove the photo?", isPresented: $isRemovingPhoto) {
            Button("Remove photo", role: .destructive) { Task { await app.removePhoto(from: visitID) } }
        } message: {
            Text(friendsSee ? "The visit stays in your journal. Friends no longer see it." : "The visit stays in your journal.")
        }
        // Over a sheet the Journal's own message is out of sight.
        .modifier(OwnUndoBar(isShown: isSheet))
        .presentsProblems()
    }

    /// Whether the photo is with friends, or on its way there.
    private var friendsSee: Bool { app.social.offersAudience && loaded.map { $0.visit.audience != .onlyMe } == true }

    // MARK: - Photo, place and time

    /// What can be done with the photo besides looking at it.
    private func photoMenu(_ visit: Visit, _ moment: Moment) -> some View {
        Menu {
            // The sample's pictures belong to the app.
            if !moment.isSample {
                Button("Save to Photos", systemImage: "square.and.arrow.down") { Task { await app.saveToPhotos(moment) } }
                    .accessibilityIdentifier("visit-save-photo")
            }
            if visit.canStillBeRetaken(on: app.now, calendar: app.calendar) {
                Button("Retake photo", systemImage: "camera") { takePhoto() }.accessibilityIdentifier("visit-retake")
            }
            Button("Remove photo", systemImage: "trash", role: .destructive) { isRemovingPhoto = true }.accessibilityIdentifier("visit-remove-photo")
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More about this photo")
        .accessibilityIdentifier("visit-more")
    }

    private func photo(_ moment: Moment, _ loaded: Loaded) -> some View {
        Button {
            let photo = ViewedPhoto(
                id: visitID, moment: moment, place: name(loaded), time: loaded.visit.startedAt, note: loaded.visit.note,
                area: loaded.place?.neighbourhood, amount: loaded.payment?.besideAPhoto
            )
            viewing = PhotoViewing(photos: [photo], first: visitID)
        } label: {
            MomentPhoto(moment: moment, place: name(loaded))
        }
        .buttonStyle(.plain)
        .photoSource(visitID, in: photos)
        .accessibilityHint("Opens the photo")
        .padding(.bottom, Space.medium)
    }

    private func name(_ loaded: Loaded) -> String { loaded.place?.name ?? "Place not known" }

    /// The place, which opens on the map, and when it was.
    private func headline(_ loaded: Loaded) -> some View {
        Button { showOnMap(loaded.place) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                    Text(name(loaded))
                        .contentTransition(.opacity)
                        .type(.display)
                        .shrinksToFit(.display, lines: 2)
                        .multilineTextAlignment(.leading)
                    if loaded.place != nil {
                        Image(systemName: "chevron.right")
                            .font(TextRole.stamp.font)
                            .foregroundStyle(Color.secondaryInk)
                            .accessibilityHidden(true)
                    }
                }
                Facts(whenAndWhere(loaded)).type(.sub).contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .disabled(loaded.place == nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(loaded.place == nil ? "" : "Shows the place on the map")
        .accessibilityIdentifier("visit-place")
    }

    /// "24 Dec, 4:15 PM · Mylapore"
    private func whenAndWhere(_ loaded: Loaded) -> [String?] {
        [(time ?? loaded.visit.startedAt).stamp, loaded.place?.neighbourhood]
    }

    // MARK: - What you had

    @ViewBuilder
    private func what(_ loaded: Loaded) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot("fork.knife").foregroundStyle(Color.secondaryInk)
            // Grows with what was had instead of hiding the end of it.
            TextField("What did you have?", text: $note, axis: .vertical)
                .focused($isWriting)
                .submitLabel(.done)
                .accessibilityIdentifier("visit-note")
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Row.height)
        .padding(.top, Space.small)
        let offered = chips(loaded)
        if !offered.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Space.small) {
                    ForEach(offered, id: \.self) { dish in
                        Button { add(dish.uppercasedFirst) } label: { ChoiceChip(title: dish.uppercasedFirst, isOn: false) }
                            .buttonStyle(ChipStyle())
                            .accessibilityHint("Adds it to what you had")
                            .accessibilityIdentifier("visit-chip")
                    }
                }
                .padding(.horizontal, Space.page)
            }
            .scrollIndicators(.hidden)
            // The chips run to the screen's edges; the first one stands on the margin.
            .padding(.horizontal, -Space.page)
            .padding(.bottom, Space.small)
        }
    }

    /// What fits in the two lines under a photo, as when the photo was taken.
    private static let longestNote = 80

    /// The return key says done. A note is one line of words, however it wraps.
    /// Only while writing: a longer note from elsewhere isn't cut by being opened.
    private func tidy(_ text: String) {
        guard isWriting else { return }
        if text.contains(where: \.isNewline) {
            note = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            isWriting = false
        } else if text.count > Self.longestNote {
            note = String(text.prefix(Self.longestNote))
        }
    }

    /// What was had here before and isn't written down for this visit yet.
    private func chips(_ loaded: Loaded) -> [String] {
        loaded.usual.filter {
            note.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) == nil && note.count + $0.count + 2 <= Self.longestNote
        }
    }

    private func add(_ chip: String) {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        note = text.isEmpty ? chip : "\(text), \(chip)"
        saveNote()
    }

    private func company(_ loaded: Loaded) -> Binding<[String]> {
        Binding {
            loaded.company
        } set: { names in
            guard names != self.loaded?.company else { return }
            self.loaded?.company = names
            Task { await app.setCompany(names, for: visitID) }
        }
    }

    // MARK: - The payment

    @ViewBuilder
    private func payment(_ loaded: Loaded) -> some View {
        if let payment = loaded.payment {
            Button { sheet = .payment } label: { PaidRow(shop: loaded.paidAt ?? "Paid", amount: payment.besideAPhoto) }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(["Paid", loaded.paidAt, payment.besideAPhoto].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Change or remove the payment")
                .accessibilityIdentifier("visit-payment")
                .id(payment.entryID)
                .fades()
        } else {
            Button { sheet = .payment } label: { ActionRow(symbol: "plus", title: "Add the payment") }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("visit-add-payment")
                .fades()
        }
    }

    // MARK: - Its place, who sees it, and delete

    @ViewBuilder
    private func settings(_ loaded: Loaded) -> some View {
        Button { sheet = .place } label: {
            ActionRow(symbol: "mappin.and.ellipse", title: loaded.place == nil ? "Choose the place" : "Change the place")
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("visit-change-place")

        if let place = loaded.place, place.isAddedByUser {
            Button { sheet = .editPlace } label: { ActionRow(symbol: "pencil", title: "Edit \(place.name)") }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("visit-edit-place")
        }

        when(loaded)

        if app.social.offersAudience {
            AudienceMenu(audience: audience(loaded))
        } else {
            // Without friends there is one thing to say, for the day there are some.
            Toggle(isOn: onlyMe(loaded)) {
                HStack(spacing: Space.medium) {
                    IconSlot("lock")
                    Text("Only me")
                }
            }
            .tint(Color.secondaryInk)
            .frame(minHeight: Row.height)
            .accessibilityIdentifier("visit-only-me")
        }

        if loaded.visit.moment != nil, loaded.place != nil { ShareVisitButton(visitID: visitID) }

        Color.clear.frame(height: Space.small).accessibilityHidden(true)

        Button(role: .destructive) { delete() } label: {
            ActionRow(symbol: "trash", title: "Delete visit").foregroundStyle(.red)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("visit-delete")
    }

    /// When it was, up to now.
    private func when(_ loaded: Loaded) -> some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        return HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.medium) {
            IconSlot("clock")
            line {
                Text("When").frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                DatePicker(
                    "When", selection: Binding { min(time ?? loaded.visit.startedAt, app.now) } set: { time = $0 },
                    in: ...app.now, displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .accessibilityIdentifier("visit-when")
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(minHeight: Row.height)
    }

    /// Follows the kind of place until it is set here.
    private func audience(_ loaded: Loaded) -> Binding<Visit.Audience> {
        Binding {
            loaded.visit.audience
        } set: { audience in
            self.loaded?.visit.audience = audience
            Task { await app.setAudience(audience, for: visitID) }
        }
    }

    private func onlyMe(_ loaded: Loaded) -> Binding<Bool> {
        let audience = audience(loaded)
        return Binding { audience.wrappedValue == .onlyMe } set: { audience.wrappedValue = $0 ? .onlyMe : .friends }
    }

    // MARK: - Doing

    private func load() async {
        guard !isLeaving, let journal = app.journal, let ledger = app.store else { return }
        do {
            guard let visit = try await journal.visit(visitID), !visit.isDeleted else {
                // Deleted from somewhere else: there is nothing left to show.
                if !isLeaving {
                    isLeaving = true
                    dismiss()
                }
                return
            }
            var next = Loaded(visit: visit)
            if let placeID = visit.placeID, let page = try await journal.placePage(placeID) {
                next.place = page.place
                next.usual = page.usual
            }
            next.company = try await journal.companions(at: visitID).map(\.name)
            next.knownCompany = try await journal.companions().map(\.name)
            // The journal names the visit; the ledger says what stands behind it.
            next.payment = try await ledger.visitPayments(for: [visitID])[visitID]
            if let payment = next.payment {
                next.paidAt = try? await ledger.detail(for: payment.entryID).row.entry.merchantName
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // What is being typed is newer than what was read.
            if loaded == nil || !isWriting { note = visit.note }
            // A new payment, place or photo fades over the old one. The first read stands there at once.
            withAnimation(loaded == nil ? nil : Motion.fade) { loaded = next }
            #if DEBUG
            applyDebug()
            #endif
        } catch is CancellationError {
            return
        } catch {
            app.problem = "This visit couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    private func saveNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isLeaving, let loaded, text != loaded.visit.note else { return }
        self.loaded?.visit.note = text
        Task { await app.setNote(text, for: visitID) }
    }

    private func saveTime() {
        guard !isLeaving, let picked = time else { return }
        guard let loaded, picked != loaded.visit.startedAt else { return time = nil }
        Task {
            await app.setStart(picked, for: visitID)
            // Set again meanwhile: that one is still to come.
            if time == picked { time = nil }
        }
    }

    private func takePhoto() {
        saveNote()
        if let visit = loaded?.visit { app.capture.begin(for: visit, at: loaded?.place) }
    }

    private func showOnMap(_ place: Place?) {
        guard let place else { return }
        if isSheet { dismiss() }
        app.showPlace(place.id)
    }

    private func delete() {
        guard !isLeaving else { return }
        isLeaving = true
        isWriting = false
        Task {
            if await app.removeVisit(visitID) { dismiss() } else { isLeaving = false }
        }
    }

    #if DEBUG
    private func applyDebug() {
        guard !JournalDebug.isVisitSpent else { return }
        JournalDebug.isVisitSpent = true
        switch JournalDebug.sheet {
        case "payment": sheet = .payment
        case "place": sheet = .place
        case "edit": if loaded?.place?.isAddedByUser == true { sheet = .editPlace }
        case "share": isSharing = VisitRef(id: visitID)
        case "removephoto": isRemovingPhoto = loaded?.visit.moment != nil
        default: break
        }
    }
    #endif
}

/// The Undo of what was done on this page, where nothing behind it shows one.
private struct OwnUndoBar: ViewModifier {
    var isShown: Bool

    func body(content: Content) -> some View {
        if isShown { content.visitUndoBar() } else { content }
    }
}

private extension String {
    /// "vada" was written after a comma. As a chip it starts a line.
    var uppercasedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The payment behind the visit: its check, the shop as the bank names it, and
/// the amount.
private struct PaidRow: View {
    var shop: String
    var amount: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot("checkmark")
            line {
                Text(shop)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let amount { Text(amount).type(.sub).monospacedDigit().fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true) }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }
}

/// Something to do, as a row: its symbol and what it is called.
struct ActionRow: View {
    var symbol: String
    var title: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot(symbol)
            Text(title).multilineTextAlignment(.leading)
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }
}
