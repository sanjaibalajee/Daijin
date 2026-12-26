import DaijinCore
import SwiftUI

/// One photo as the viewer shows it: the picture and the two lines under it.
struct ViewedPhoto: Identifiable, Hashable {
    /// The visit's identifier, which is also what the grid cell was marked with.
    var id: Visit.ID
    var moment: Moment
    var place: String
    var time: Date
    /// Whose it is, when it isn't the user's own.
    var person: String?
    /// What you had.
    var note = ""
    var area: String?
    /// Whole rupees, last and in gray. `nil` for no payment, and always for a friend's photo.
    var amount: String?
    /// For a friend's photo: the visit a paw goes to, and whether it has one of the user's.
    var paw: Paw?

    struct Paw: Hashable {
        var visit: SharedVisit.ID
        var isOn: Bool
    }
}

/// What the viewer opens with: the photos to page through, and the one to start on.
struct PhotoViewing: Identifiable {
    var photos: [ViewedPhoto]
    var first: Visit.ID
    /// The photo in front once the user has paged on.
    var front: Visit.ID?

    var id: Visit.ID { first }
}

extension View {
    /// Marks a cell as the place a photo grows out of and returns to.
    func photoSource(_ id: Visit.ID, in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace)
    }

    /// For the scroll view that holds the cells: behind the viewer it moves
    /// along, so the photo in front has a cell on screen to return to.
    ///
    /// - Parameter row: The identifier the photo's row has in the list.
    func followsPhotoViewer(_ viewing: PhotoViewing?, row: @escaping (Visit.ID) -> some Hashable = { $0 }) -> some View {
        ScrollViewReader { page in
            onChange(of: viewing?.front) { _, front in
                if let front { page.scrollTo(row(front)) }
            }
        }
    }

    /// Opens photos full screen on black, growing out of the cell marked with
    /// `photoSource`. Set `viewing` to open it; it clears itself on closing.
    func photoViewer(_ viewing: Binding<PhotoViewing?>, in namespace: Namespace.ID) -> some View {
        fullScreenCover(item: viewing) { shown in
            PhotoViewer(viewing: shown, namespace: namespace) { front in
                if viewing.wrappedValue != nil, viewing.wrappedValue?.front != front { viewing.wrappedValue?.front = front }
            }
        }
    }
}

/// A photo on black, in both modes, with nothing drawn on it. Under it: the
/// place and the time; then who, what was had, the area, and the amount last.
struct PhotoViewer: View {
    var viewing: PhotoViewing
    var namespace: Namespace.ID
    /// Told which photo is in front as the user pages.
    var onPage: (Visit.ID) -> Void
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
        .onChange(of: current) { _, front in if let front { onPage(front) } }
        .onAppear { if current == nil { current = viewing.first } }
        .accessibilityAction(.escape) { dismiss() }
    }
}

private struct PhotoPage: View {
    var photo: ViewedPhoto
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Given or taken back here, before the photo's own facts say so.
    @State private var hasPaw: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            MomentPhoto(moment: photo.moment, place: photo.place)
                .frame(maxWidth: .infinity)
            HStack(alignment: .top, spacing: Space.small) {
                lines
                if let paw = photo.paw {
                    PawButton(isOn: hasPaw ?? paw.isOn, name: "\(photo.person ?? "")’s visit to \(photo.place)") { isOn in
                        hasPaw = isOn
                        Task { if await !app.social.setPaw(isOn, on: paw.visit) { hasPaw = nil } }
                    }
                }
            }
            .padding(.horizontal, Space.small)
        }
        .padding(.horizontal, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 2) {
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
            line {
                Text(photo.place).fontWeight(.semibold).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                Text(photo.time.stamp).type(.sub).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
            Facts([photo.person, photo.note, photo.area, photo.amount]).type(.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("photo-lines")
    }
}
