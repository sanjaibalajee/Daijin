import DaijinCore
import SwiftUI

/// After Keep, where nobody knew the place: the photo is safe, and this asks
/// for the one thing that is missing. It can be left for later.
struct WhereStage: View {
    var session: CaptureSession
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                if let image = session.image {
                    CapturedPhoto(image: image, place: nil, stage: .place)
                        .frame(maxWidth: typeSize.isAccessibilitySize ? 140 : 220)
                        .frame(maxWidth: .infinity)
                }
                Text("Kept. Where is this?")
                    .type(.title)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("kept-where")
                if session.isFinding || session.isKeeping {
                    FindingThePlace().fades()
                } else {
                    WhereChoices(session: session).fades()
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.medium)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .motion(Motion.move, value: session.isFinding)
        .motion(Motion.move, value: session.choices.map(\.id))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            QuietButton("Say it later") { session.close() }
                .foregroundStyle(.white)
                .disabled(session.isKeeping)
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .background(Color.black)
                .accessibilityHint("Opens the visit in Journal")
                .accessibilityIdentifier("place-later")
        }
        .findsPlace(for: session)
        .accessibilityAction(.escape) { if !session.isKeeping { session.close() } }
    }
}

/// Up to three places it may be, what would find it, and search for every other one.
struct WhereChoices: View {
    var session: CaptureSession
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(session.choices) { place in
                Button { session.choose(place) } label: {
                    PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood, height: Row.target)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("place-choice")
            }
            switch session.hindrance {
            case .notAsked:
                line("location", "Find it for me", identifier: "place-find") { Task { await session.findForMe() } }
            case .refused:
                line("location.slash", "Turn on location", identifier: "place-location") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .accessibilityHint("Opens Settings")
            case nil:
                EmptyView()
            }
            line("magnifyingglass", "Search", identifier: "place-search") { session.isSearching = true }
        }
    }

    private func line(_ symbol: String, _ name: String, identifier: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { PlaceLine(symbol: symbol, name: name, height: Row.target) }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier(identifier)
    }
}

struct FindingThePlace: View {
    var body: some View {
        HStack(spacing: Space.small) {
            ProgressView()
            Text("Finding the place").type(.sub)
        }
        .frame(minHeight: Row.target)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("place-finding")
    }
}

extension View {
    /// The search for places, over the look and after Keep.
    func findsPlace(for session: CaptureSession) -> some View { modifier(FindsPlace(session: session)) }
}

private struct FindsPlace: ViewModifier {
    @Bindable var session: CaptureSession

    func body(content: Content) -> some View {
        content.sheet(isPresented: $session.isSearching) {
            PlacePicker(title: "Where is this?", city: session.city, town: session.town, kind: session.kind, spot: session.spot) {
                session.choose($0, isPlaced: true)
            }
        }
    }
}
