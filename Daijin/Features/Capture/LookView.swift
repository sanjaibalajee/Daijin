import DaijinCore
import SwiftUI

/// The look before keeping: the photo, where it is, what was had, and the two
/// things to do. Nothing has been saved or sent when this shows.
struct LookStage: View {
    @Bindable var session: CaptureSession
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isWriting: Bool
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
    }

    private var lines: Lines {
        Lines(isFinding: session.isFinding, place: session.place?.id, choices: session.choices.map(\.id), usual: session.usual, amount: session.amount)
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
        .motion(Motion.move, value: lines)
        .frame(maxWidth: 640)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .sheet(isPresented: $session.isSearching) {
            PlacePicker(title: "Where is this?", city: session.city, kind: session.kind, spot: session.spot) {
                session.choose($0, isPlaced: true)
            }
        }
        .accessibilityAction(.escape) { session.retake() }
    }

    @ViewBuilder
    private var photo: some View {
        if let image = session.image {
            CapturedPhoto(image: image, place: session.place?.name, stage: .look)
                .onTapGesture { isWriting = false }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: typeSize.isAccessibilitySize ? Space.medium : Space.row) {
            // At the largest text the end is below the edge, and a warning that
            // has to be scrolled to isn't one. There it comes first.
            if typeSize.isAccessibilitySize { billLine }
            // One takes the other's place, so they lie on each other meanwhile.
            ZStack(alignment: .topLeading) { whereItIs }
                .frame(maxWidth: .infinity, alignment: .leading)
            // Above the field: they come in late, and the field and Keep must not
            // move away from under a finger.
            if !session.usual.isEmpty { chips.fades() }
            noteField
            if !typeSize.isAccessibilitySize { billLine }
        }
    }

    /// Said once, at the first photo ever.
    @ViewBuilder
    private var billLine: some View {
        if session.showsBillLine {
            Text("A bill in the photo shows the amount.")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bill-line")
        }
    }

    // MARK: - Where

    @ViewBuilder
    private var whereItIs: some View {
        if let place = session.place {
            known(place).id(place.id).fades()
        } else if session.isFinding {
            HStack(spacing: Space.small) {
                ProgressView()
                Text("Finding the place").type(.sub)
            }
            .frame(minHeight: Row.target)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("place-finding")
            .fades()
        } else {
            unknown.fades()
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
            Facts([place.neighbourhood, session.amount]).type(.sub).accessibilityIdentifier("look-facts")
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
                    PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood, height: Row.target)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("place-choice")
            }
            Button { session.isSearching = true } label: {
                PlaceLine(symbol: "magnifyingglass", name: "Search", height: Row.target)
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
                    Button {
                        session.toggle(dish)
                        picks += 1
                    } label: {
                        HStack(spacing: Space.half) {
                            // Never by its fill alone.
                            if isOn { Image(systemName: "checkmark").font(TextRole.stamp.font) }
                            Text(dish.prefix(1).uppercased() + dish.dropFirst()).font(TextRole.sub.font)
                        }
                        .lineLimit(1)
                        .foregroundStyle(isOn ? Color.black : Color.white)
                        .padding(.horizontal, Space.row)
                        .frame(minHeight: 34)
                        .background(isOn ? Color.white : Color.clear, in: .capsule)
                        .overlay { Capsule().strokeBorder(Color.secondaryInk.opacity(isOn ? 0 : 0.6)) }
                        .frame(minHeight: Row.target)
                        .contentShape(.rect)
                        .motion(Motion.quick, value: isOn)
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

/// Gives a little under the finger. Its own colors stay as they are.
private struct ChipStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
