import DaijinCore
import SwiftUI

/// The look before keeping: the photo, where it is, who will see it, and Keep.
/// What was had and with whom is one tap further. Nothing is a visit yet when
/// this shows, and nothing has been sent.
struct LookStage: View {
    @Bindable var session: CaptureSession
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isWriting: Bool
    @State private var showsMore = false
    /// Counts chips tapped, for the hand to feel.
    @State private var picks = 0

    /// What the lines under the photo depend on. They change as one movement,
    /// and the photo above them makes the room.
    private struct Lines: Equatable {
        var isFinding: Bool
        var place: Place.ID?
        var choices: [Place.ID]
        var usual: [String]
        var amount: String?
        var back: String?
        var asksKind: Bool
        var hindrance: CaptureSession.Hindrance?
        var showsMore: Bool
        var isPaid: Bool
    }

    private var lines: Lines {
        Lines(
            isFinding: session.isFinding, place: session.place?.id, choices: session.choices.map(\.id), usual: session.usual, amount: session.shownAmount,
            back: session.wish ?? session.back, asksKind: session.asksKind, hindrance: session.hindrance, showsMore: showsMore, isPaid: session.window != nil
        )
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The largest text needs the room, so the photo steps back.
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.medium) {
                        photo.frame(maxWidth: 180).frame(maxWidth: .infinity)
                        details
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.small)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                // The photo takes what the words leave, and gives way to the keyboard.
                VStack(alignment: .leading, spacing: Space.small) {
                    photo
                        .frame(minHeight: 120)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(-1)
                    details
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.small)
            }
        }
        .motion(Motion.move, value: lines)
        .frame(maxWidth: 640)
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .findsPlace(for: session)
        .alert(problemTitle, isPresented: Binding { session.keepProblem != nil } set: { if !$0 { session.keepProblem = nil } }, presenting: session.keepProblem) { problem in
            Button("Try again") { Task { await session.keep() } }
            if problem == .other { Button("Save to Photos") { Task { await session.saveToPhotos() } } }
            Button("Not now", role: .cancel) {}
        } message: { problem in
            switch problem {
            case .full: Text("Make some room on it, then keep the photo. It waits here.")
            case .other: Text("It is still here. You can also save it to Photos.")
            }
        }
        .accessibilityAction(.escape) { if !session.isKeeping { session.close() } }
    }

    private var problemTitle: Text {
        Text(session.keepProblem == .full ? "Your iPhone is full" : "The photo couldn’t be kept")
    }

    private var top: some View {
        HStack {
            GlassCircle("Close", symbol: "xmark") { session.close() }
                .disabled(session.isKeeping)
                .accessibilityHint("Leaves without keeping. The photo waits at the camera for a day.")
                .accessibilityIdentifier("look-close")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        // At the largest text the page scrolls under it.
        .background(Color.black)
    }

    @ViewBuilder
    private var photo: some View {
        if let image = session.image {
            CapturedPhoto(image: image, place: session.place?.name, stage: .look)
                .onTapGesture { isWriting = false }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: typeSize.isAccessibilitySize ? Space.medium : Space.half) {
            // At the largest text the end is below the edge, and a warning that
            // has to be scrolled to isn't one. There it comes first.
            if typeSize.isAccessibilitySize { billLine }
            // One takes the other's place, so they lie on each other meanwhile.
            ZStack(alignment: .topLeading) { whereItIs }
                .frame(maxWidth: .infinity, alignment: .leading)
            // Said here, before anything is kept, and not only afterwards.
            if session.offersAudience { AudienceMenu(audience: $session.audience, isQuiet: true) }
            if showsMore { more.fades() } else { moreRow.fades() }
            if !typeSize.isAccessibilitySize { billLine }
            if session.wasSavedToPhotos {
                Label("Saved to Photos", systemImage: "checkmark").type(.sub).accessibilityIdentifier("look-saved")
            }
        }
        .disabled(session.isKeeping)
    }

    /// Said once, before the first photo that somebody else would see.
    @ViewBuilder
    private var billLine: some View {
        if session.showsBillLine {
            Label("Is the bill in the photo? Friends could read the amount.", systemImage: "exclamationmark.circle")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("bill-line")
        }
    }

    // MARK: - Where

    @ViewBuilder
    private var whereItIs: some View {
        if let place = session.place {
            known(place).id(place.id).fades()
        } else if session.isFinding {
            FindingThePlace().fades()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                    Text("Where is this?").fontWeight(.semibold).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let amount = session.shownAmount { Text(amount).type(.sub).monospacedDigit() }
                }
                .padding(.bottom, Space.half)
                WhereChoices(session: session)
            }
            .fades()
        }
    }

    /// As a visit reads everywhere: the place and the time, then the area and
    /// the amount last.
    private func known(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            NameThenTime {
                Button { session.isSearching = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                        Text(place.name).type(.title).foregroundStyle(.white).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place.name)
                .accessibilityHint("Changes the place")
                .accessibilityIdentifier("look-place")
                if let time = session.takenAt {
                    Text(time.formatted(date: .omitted, time: .shortened)).type(.sub)
                }
            }
            Facts([place.neighbourhood, session.shownAmount]).type(.sub).accessibilityIdentifier("look-facts")
            if let wish = session.wish {
                Text(wish).type(.sub).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("look-wish").fades()
            } else if let back = session.back {
                Text(back).type(.sub).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("look-back").fades()
            }
            if session.asksKind { kind(of: place).fades() }
        }
        .frame(minHeight: Row.target)
    }

    /// Apple's guess, for the user to put right: friends see a café, and not
    /// "a place" that nobody knows the kind of.
    private func kind(of place: Place) -> some View {
        Menu {
            Picker("Kind of place", selection: Binding { place.category } set: { session.setKind($0) }) {
                ForEach(PlaceCategory.allCases, id: \.self) { Label($0 == .other ? "Something else" : $0.name, systemImage: $0.symbol).tag($0) }
            }
        } label: {
            HStack(spacing: Space.half) {
                Image(systemName: place.category.symbol)
                Text(place.category == .other ? "What kind of place?" : place.category.name)
                Image(systemName: "chevron.down").font(TextRole.stamp.font)
            }
            .type(.sub)
            .frame(minHeight: Row.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Kind of place")
        .accessibilityValue(place.category == .other ? "Not said" : place.category.name)
        .accessibilityIdentifier("look-kind")
    }

    // MARK: - What you had, and with whom

    /// How it stands, or what there is to say.
    private var moreRow: some View {
        let said = [session.note, session.company.isEmpty ? "" : "with \(session.company.formatted(.list(type: .and)))", paidAt ?? ""].filter { !$0.isEmpty }
        return Button { showsMore = true } label: {
            HStack(spacing: Space.medium) {
                IconSlot("fork.knife")
                Text(said.isEmpty ? "What did you have?" : said.joined(separator: " · "))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(TextRole.stamp.font)
            }
            .foregroundStyle(Color.secondaryInk)
            .frame(minHeight: Row.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("What you had, and who was there")
        .accessibilityIdentifier("look-more")
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: typeSize.isAccessibilitySize ? Space.medium : Space.half) {
            if !session.usual.isEmpty { chips.fades() }
            noteField
            CompanyRow(names: $session.company, known: session.knownCompany, suggestsFriends: session.kind == app.ledger)
            if let paidAt { payment(paidAt) }
        }
    }

    private var paidAt: String? {
        session.window.map { "Paid at \($0.openedAt.formatted(date: .omitted, time: .shortened))" }
    }

    /// The payment the photo would go with, for whoever took it somewhere else.
    private func payment(_ words: String) -> some View {
        HStack(spacing: Space.medium) {
            IconSlot("indianrupeesign").foregroundStyle(Color.secondaryInk)
            Facts([words, session.shownAmount]).type(.sub).frame(maxWidth: .infinity, alignment: .leading)
            Button("Not this payment") { session.refuseWindow() }
                .font(TextRole.sub.font)
                .foregroundStyle(.white)
                .frame(minHeight: Row.target)
                .contentShape(.rect)
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("look-not-payment")
        }
    }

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
                    Button {
                        session.toggle(dish)
                        picks += 1
                    } label: {
                        ChoiceChip(title: dish.prefix(1).uppercased() + dish.dropFirst(), isOn: isOn)
                    }
                    .buttonStyle(ChipStyle())
                    .accessibilityLabel(dish)
                    .accessibilityValue(isOn ? "Added" : "")
                    .accessibilityIdentifier("look-chip")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sensoryFeedback(Haptic.selection, trigger: picks)
    }

    // MARK: - Keep and Retake

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.small))
        return layout {
            if !typeSize.isAccessibilitySize { retake }
            WideButton("Keep", isBusy: session.isKeeping) {
                isWriting = false
                Task { await session.keep() }
            }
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
