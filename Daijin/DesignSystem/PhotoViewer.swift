import DaijinCore
import SwiftUI

/// One photo as the viewer shows it: the picture and the two lines under it.
struct ViewedPhoto: Identifiable, Hashable {
    /// The visit's identifier, which is also what the grid cell was marked with.
    var id: Visit.ID
    var moment: Moment
    var place: String
    var time: Date
    /// What you had.
    var note = ""
    var area: String?
    /// Whole rupees, last and in gray. `nil` for no payment, and always for a friend's photo.
    var amount: String?
}

/// What the viewer opens with: the photos to page through, and the one to start on.
struct PhotoViewing: Identifiable {
    var photos: [ViewedPhoto]
    var first: Visit.ID

    var id: Visit.ID { first }
}

extension View {
    /// Marks a cell as the place a photo grows out of and returns to.
    func photoSource(_ id: Visit.ID, in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace)
    }

    /// Opens photos full screen on black, growing out of the cell marked with
    /// `photoSource`. Set `viewing` to open it; it clears itself on closing.
    func photoViewer(_ viewing: Binding<PhotoViewing?>, in namespace: Namespace.ID) -> some View {
        fullScreenCover(item: viewing) { PhotoViewer(viewing: $0, namespace: namespace) }
    }
}

/// A photo on black, in both modes, with nothing drawn on it. Under it: the
/// place and the time; then what you had, the area, and the amount last.
struct PhotoViewer: View {
    var viewing: PhotoViewing
    var namespace: Namespace.ID
    @Environment(\.dismiss) private var dismiss
    @State private var current: Visit.ID?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(viewing.photos) { photo in
                    PhotoPage(photo: photo)
                        .containerRelativeFrame(.horizontal)
                        .id(photo.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .type(.body)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.circle)
                    .floatingSurface(in: .circle, isInteractive: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("photo-close")
        }
        // Black whatever the iPhone is set to.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        // It returns to the cell of the photo in front, not the one it came from.
        .navigationTransition(.zoom(sourceID: current ?? viewing.first, in: namespace))
        .onAppear { if current == nil { current = viewing.first } }
        .accessibilityAction(.escape) { dismiss() }
    }
}

private struct PhotoPage: View {
    var photo: ViewedPhoto
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            MomentPhoto(moment: photo.moment, place: photo.place)
            VStack(alignment: .leading, spacing: 2) {
                let line = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
                line {
                    Text(photo.place).fontWeight(.semibold).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                    Text(photo.time.stamp).type(.sub).fixedSize()
                }
                if !detail.isEmpty { Text(detail).type(.sub).monospacedDigit() }
            }
            .padding(.horizontal, Space.small)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("photo-lines")
        }
        .padding(.horizontal, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var detail: String {
        [photo.note, photo.area ?? "", photo.amount ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
