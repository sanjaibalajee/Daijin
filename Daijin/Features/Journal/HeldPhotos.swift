import DaijinCore
import SwiftUI

/// The photos a picture to share leaves out, since not every friend sees their
/// visit: a switch for each puts it back.
struct HeldPhotos: View {
    var photos: [SharePhoto]
    @Binding var chosen: Set<Visit.ID>
    /// The day, as it tells these photos apart: of a week the weekday.
    var day: Date.FormatStyle = .dateTime.day().month(.wide)

    var body: some View {
        ForEach(photos) { item in
            Toggle(isOn: Binding { chosen.contains(item.id) } set: { if $0 { chosen.insert(item.id) } else { chosen.remove(item.id) } }) {
                HStack(spacing: Space.medium) {
                    MomentPhoto(moment: item.moment, place: item.placeName, radius: Radius.small).frame(width: 36).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.placeName)
                        Text(item.shownStart.formatted(day)).type(.sub)
                    }
                }
            }
            .tint(Color.tintLeaf)
            .padding(.vertical, Space.half)
            .frame(minHeight: Row.height)
            .accessibilityHint("Puts the photo on the picture")
            .accessibilityIdentifier("held-photo")
        }
    }
}

/// The same behind one line, for a picture that has its page to itself: how many
/// were left out, and a sheet to put them back in.
struct HeldPhotosButton: View {
    var photos: [SharePhoto]
    @Binding var chosen: Set<Visit.ID>
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            Label(words, systemImage: "lock").contentTransition(.numericText()).font(TextRole.sub.font)
        }
        .buttonStyle(.quietCapsule)
        .accessibilityHint("Shows them, to put one on the picture")
        .accessibilityIdentifier("held-photos")
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                Page { HeldPhotos(photos: photos, chosen: $chosen) }
                    .navigationTitle("Private photos")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isOpen = false }.accessibilityIdentifier("held-done")
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .sensoryFeedback(Haptic.selection, trigger: chosen)
        }
    }

    private var words: String {
        let left = photos.count { !chosen.contains($0.id) }
        return left == 0 ? "Private photos are on it" : left == 1 ? "1 private photo left out" : "\(left) private photos left out"
    }
}
