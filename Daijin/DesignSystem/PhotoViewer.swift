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
    /// Who took it, for a friend's photo. Their name opens their page.
    var author: SocialProfile?
    /// The visit a report would be about.
    var visit: SharedVisit?
    /// Where it was, when the journal doesn't know.
    var spot: SharedSpot?

    /// The journal's visit behind the user's own photo as friends see it. `nil`
    /// when it was shared from another iPhone.
    var journalVisit: Visit.ID?

    /// Taken by the user.
    var isOwn: Bool { author == nil }
    /// The visit a picture can be made of, to hand on.
    var handedOn: Visit.ID? { isOwn ? (spot == nil ? id : journalVisit) : nil }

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
    ///
    /// The place and the person under a photo lead to the map and to their page
    /// by themselves, from wherever the viewer was opened.
    func photoViewer(_ viewing: Binding<PhotoViewing?>, in namespace: Namespace.ID) -> some View {
        modifier(PhotoViewerCover(viewing: viewing, namespace: namespace))
    }
}

private struct PhotoViewerCover: ViewModifier {
    @Binding var viewing: PhotoViewing?
    var namespace: Namespace.ID
    /// Where the user went from a photo. Followed once the viewer is off the
    /// screen: a page opened under it would never be seen to open.
    @State private var next: (() -> Void)?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $viewing) {
            next?()
            next = nil
        } content: { shown in
            PhotoViewer(viewing: shown, namespace: namespace) { front in
                if viewing != nil, viewing?.front != front { viewing?.front = front }
            } leave: { then in
                next = then
                viewing = nil
            }
        }
    }
}

/// A photo on black, in both modes, with nothing drawn on it. Under it: the
/// place and the time; then who, what was had, the area, and the amount last.
/// Pinched or tapped twice it gets larger, and the lines make way.
struct PhotoViewer: View {
    var viewing: PhotoViewing
    var namespace: Namespace.ID
    /// Told which photo is in front as the user pages.
    var onPage: (Visit.ID) -> Void
    /// Closes the viewer, then does this.
    var leave: (@escaping () -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var current: Visit.ID?
    @State private var isZoomed = false
    @State private var reporting: ViewedPhoto?
    @State private var spotShown: SharedSpot?

    private var front: ViewedPhoto? { viewing.photos.first { $0.id == current ?? viewing.first } }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(viewing.photos) { photo in
                    PhotoPage(photo: photo, isInFront: photo.id == front?.id, isZoomed: $isZoomed, leave: leave) { spotShown = $0 }
                        .containerRelativeFrame(.horizontal)
                        .id(photo.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        // A photo made larger runs to the screen's edges.
        .scrollClipDisabled()
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { controls }
        // Black whatever the iPhone is set to.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        // Larger, a finger moves the photo. Back at its own size, it closes the viewer again.
        .interactiveDismissDisabled(isZoomed)
        // It returns to the cell of the photo in front, not the one it came from.
        .navigationTransition(.zoom(sourceID: current ?? viewing.first, in: namespace))
        .onChange(of: current) { _, front in
            isZoomed = false
            if let front { onPage(front) }
        }
        .onAppear { if current == nil { current = viewing.first } }
        .accessibilityAction(.escape) { dismiss() }
        .sheet(item: $reporting) { photo in
            if let author = photo.author {
                // Reported, the visit is gone from everywhere, and from here.
                ReportSheet(profile: author, visit: photo.visit) { dismiss() }
            }
        }
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .presentsProblems()
    }

    /// Close at one side; at the other what can be done with this photo.
    private var controls: some View {
        HStack {
            Button { dismiss() } label: { ViewerCircle(symbol: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("photo-close")
            Spacer()
            if let front, !isZoomed {
                if let visit = front.handedOn {
                    ShareVisitButton(visitID: visit, look: .floating).fades()
                } else if front.author != nil, front.visit != nil {
                    Menu {
                        Button("Report this visit", systemImage: "flag") { reporting = front }
                            .accessibilityIdentifier("photo-report")
                    } label: {
                        ViewerCircle(symbol: "ellipsis")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More about this photo")
                    .accessibilityIdentifier("photo-more")
                    .fades()
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Space.page)
        .padding(.top, Space.small)
        .motion(Motion.fade, value: isZoomed)
    }
}

/// A control over the photo's black.
private struct ViewerCircle: View {
    var symbol: String

    var body: some View {
        Image(systemName: symbol)
            .type(.body)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: Row.target, height: Row.target)
            .contentShape(.circle)
            .floatingSurface(in: .circle, isInteractive: true)
    }
}

private struct PhotoPage: View {
    var photo: ViewedPhoto
    var isInFront: Bool
    @Binding var isZoomed: Bool
    var leave: (@escaping () -> Void) -> Void
    /// A place only the friend has, which the user's map can't show.
    var showSpot: (SharedSpot) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Given or taken back here, before the photo's own facts say so.
    @State private var hasPaw: Bool?
    /// Counts the times the photo swung back to rest.
    @State private var settles = 0
    /// The journal's place of the user's own photo.
    @State private var ownPlace: Place.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Zooming(isZoomed: isInFront ? $isZoomed : .constant(false), isInFront: isInFront, settled: { settles += 1 }) {
                MomentPhoto(moment: photo.moment, place: photo.place).environment(app)
            }
            .aspectRatio(3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .sensoryFeedback(Haptic.settled, trigger: settles)
            // Larger, it covers what stands around it.
            .zIndex(isZoomed ? 1 : 0)
            HStack(spacing: Space.small) {
                lines
                if let paw = photo.paw {
                    PawButton(isOn: hasPaw ?? paw.isOn, name: "\(photo.person ?? "")’s visit to \(photo.place)") { isOn in
                        hasPaw = isOn
                        Task { if await !app.social.setPaw(isOn, on: paw.visit) { hasPaw = nil } }
                    }
                }
            }
            .padding(.horizontal, Space.small)
            .opacity(isZoomed && isInFront ? 0 : 1)
            .allowsHitTesting(!isZoomed)
            .accessibilityHidden(isZoomed)
            .motion(Motion.fade, value: isZoomed)
        }
        .padding(.horizontal, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.id) {
            guard photo.isOwn, photo.spot == nil else { return }
            ownPlace = try? await app.journal?.visit(photo.id)?.placeID
        }
    }

    /// The place opens on the map, and the second line the friend's page.
    /// Heard, they are one thing with an action for each.
    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openPlace) {
                let line = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
                line {
                    Text(photo.place).fontWeight(.semibold).foregroundStyle(.white).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text(app.photoTime(photo.time)).type(.sub).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                }
                // Easy to hit, and still close to the line below.
                .frame(minHeight: Row.target, alignment: .bottom)
            }
            .allowsHitTesting(photo.spot != nil || ownPlace != nil)
            .accessibilityHint("Shows the place on the map")
            if let author = photo.author {
                Button { leave { app.social.show(author) } } label: { facts.frame(minHeight: Row.target, alignment: .top) }
                    .accessibilityHint("Opens their page")
            } else {
                facts
            }
        }
        .buttonStyle(PressableStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("photo-lines")
    }

    private var facts: some View {
        Facts([photo.person, photo.note, photo.area, photo.amount]).type(.sub).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openPlace() {
        if let spot = photo.spot {
            guard app.social.mapID(of: spot) != nil else { return showSpot(spot) }
            leave { _ = app.showOnMap(spot) }
        } else if let ownPlace {
            leave { app.showPlace(ownPlace) }
        }
    }
}
