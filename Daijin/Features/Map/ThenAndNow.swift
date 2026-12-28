import DaijinCore
import SwiftUI

/// The first photo of a place and the newest, side by side, each with its day
/// and what was had, and the amount last. A finger drawn across the two goes
/// through every photo in between, on the newer side, and leaves it there.
struct ThenAndNow: View {
    var pair: FirstAndLatest
    /// The same visits as the viewer pages through them.
    var photos: [ViewedPhoto]
    @Binding var viewing: PhotoViewing?
    var namespace: Namespace.ID
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The visit beside the first. `nil` is the newest, whichever that is by now.
    @State private var beside: Visit.ID?
    @State private var width: CGFloat = 0
    /// Counts the photos a finger went through, for the hand to feel.
    @State private var steps = 0

    private var index: Int { beside.flatMap { id in pair.visits.firstIndex { $0.id == id } } ?? pair.visits.count - 1 }

    var body: some View {
        HStack(alignment: .top, spacing: Space.small) {
            side(pair.first, says: "First photo")
            side(pair.visits[index], says: index == pair.visits.count - 1 ? "Newest photo" : "Photo \(index + 1) of \(pair.visits.count)")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: go(to: index + 1)
                    case .decrement: go(to: index - 1)
                    default: break
                    }
                }
        }
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SidewaysPan(moved: { spot in if width > 0 { go(to: pair.index(at: spot.x / width)) } }))
        .sensoryFeedback(Haptic.selection, trigger: steps)
        // Closing, a photo goes back to where it stands: so it has to stand here.
        .onChange(of: viewing?.front) { _, front in if let front, front != pair.first.id { beside = front } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("place-pair")
        #if DEBUG
        .onAppear { if let share = MapDebug.pairAt { beside = pair.visits[pair.index(at: share)].id } }
        #endif
    }

    private func go(to next: Int) {
        guard next != index, (1..<pair.visits.count).contains(next) else { return }
        beside = pair.visits[next].id
        steps += 1
    }

    @ViewBuilder
    private func side(_ visit: Visit, says name: String) -> some View {
        if let photo = photos.first(where: { $0.id == visit.id }) {
            let day = photo.time.formatted(.dateTime.day().month(.abbreviated).year())
            Button { viewing = PhotoViewing(photos: photos, first: photo.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    MomentPhoto(moment: photo.moment, place: photo.place)
                        .photoSource(photo.id, in: namespace)
                        .padding(.bottom, Space.half)
                    Text(day).monospacedDigit()
                    // Its line is there without a note too, so nothing jumps under the finger. Where no visit has one, neither is the line.
                    if photos.contains(where: { !$0.note.isEmpty }) {
                        Text(photo.note.isEmpty ? " " : photo.note).type(.sub).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    }
                    if photos.contains(where: { $0.amount != nil }) { Text(photo.amount ?? " ").type(.sub).monospacedDigit() }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue([day, photo.note, photo.amount ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the photo")
            .accessibilityIdentifier("place-photo")
        }
    }
}
