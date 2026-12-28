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
    /// Who took it, for a friend's photo. Their name opens their page.
    var author: SocialProfile?
    /// The visit a report would be about.
    var visit: SharedVisit?
    /// The friend's visit, to answer it from here.
    var item: FeedItem?
    /// Where it was, when the journal doesn't know.
    var spot: SharedSpot?

    /// The journal's visit behind the user's own photo as friends see it. `nil`
    /// when it was shared from another iPhone.
    var journalVisit: Visit.ID?

    /// Taken by the user.
    var isOwn: Bool { author == nil }
    /// The visit a picture can be made of, to hand on.
    var handedOn: Visit.ID? { isOwn ? (spot == nil ? id : journalVisit) : nil }
}

/// What the viewer opens with: the photos to page through, and the one to start on.
struct PhotoViewing: Identifiable {
    var photos: [ViewedPhoto]
    var first: Visit.ID
    /// The photo in front once the user has paged on.
    var front: Visit.ID?
    /// Opened from the visit's own page, which then needs no way there.
    var isOnVisitPage = false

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

    /// What can be done with a friend's photo, in the viewers inside this view: it
    /// stands under the photo, at the end of its lines, in the place of reply, want and paw.
    ///
    /// - Parameter actions: Gets the photo, and what closes the viewer before
    ///   something else opens.
    func friendPhotoActions(
        @ViewBuilder _ actions: @escaping (_ photo: ViewedPhoto, _ leave: @escaping (@escaping () -> Void) -> Void) -> some View
    ) -> some View {
        environment(\.photoActions, PhotoActions { photo, leave in AnyView(actions(photo, leave)) })
    }
}

/// The buttons a page puts under a friend's photo.
struct PhotoActions {
    var view: (ViewedPhoto, @escaping (@escaping () -> Void) -> Void) -> AnyView
}

private extension EnvironmentValues {
    @Entry var photoActions: PhotoActions?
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
/// Pinched or tapped twice it gets larger, and the lines make way. Drawn down it closes.
struct PhotoViewer: View {
    var viewing: PhotoViewing
    var namespace: Namespace.ID
    /// Told which photo is in front as the user pages.
    var onPage: (Visit.ID) -> Void
    /// Closes the viewer, then does this.
    var leave: (@escaping () -> Void) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var current: Visit.ID?
    /// The user's own photos whose visit changed while they were looked at.
    @State private var changed: [ViewedPhoto.ID: ViewedPhoto] = [:]
    @State private var openVisit: VisitRef?
    /// Just put into the iPhone's Photos.
    @State private var savedPhoto: ViewedPhoto.ID?
    @State private var isZoomed = false
    @State private var reporting: ViewedPhoto?
    @State private var spotShown: SharedSpot?
    @State private var pull = PhotoPull()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var photos: [ViewedPhoto] { viewing.photos.map { changed[$0.id] ?? $0 } }
    private var front: ViewedPhoto? { photos.first { $0.id == current ?? viewing.first } }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(photos) { photo in
                    PhotoPage(photo: photo, isInFront: photo.id == front?.id, isZoomed: $isZoomed, pull: pull, leave: leave) { spotShown = $0 }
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
        .gesture(DownwardPan(isOn: !isZoomed) { pull.follow($0, reduceMotion: reduceMotion) } ended: { last in
            guard let last, PhotoPull.closes(after: last.drag, speed: last.speed) else { return pull.springBack() }
            pull.letGo(reduceMotion: reduceMotion) {
                // Nothing of it is left to be seen, so nothing moves any more.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { dismiss() }
            }
        })
        .background { PullGround(pull: pull) }
        .overlay(alignment: .top) { controls.fadesWithPull(pull) }
        // The black is the page's own, so that the photo can be drawn away from it.
        .presentationBackground(.clear)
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
        .visitSheetOverPhoto($openVisit) { Task { await refresh() } }
        // Deleted or changed here, or on the visit's page over it.
        .onChange(of: app.journalRevision) { Task { await refresh() } }
        // From the visit's page the user went to the map, or to a friend.
        .onChange(of: app.placeToShow) { _, place in if place != nil { dismiss() } }
        .onChange(of: app.social.asked) { _, asked in if asked != nil { dismiss() } }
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
                    HStack(spacing: Space.small) {
                        ShareVisitButton(visitID: visit)
                        ownMenu(front, visit)
                    }
                    .fades()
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

    /// What can be done with the user's own photo: its visit first.
    private func ownMenu(_ photo: ViewedPhoto, _ visit: Visit.ID) -> some View {
        Menu {
            if !viewing.isOnVisitPage {
                Button("Open the visit", systemImage: "text.below.photo") { openVisit = VisitRef(id: visit) }.accessibilityIdentifier("photo-visit")
            }
            // The sample's pictures belong to the app.
            if !photo.moment.isSample {
                Button("Save to Photos", systemImage: "square.and.arrow.down") { save(photo) }.accessibilityIdentifier("photo-save")
            }
            if !viewing.isOnVisitPage {
                Button("Delete visit", systemImage: "trash", role: .destructive) { Task { await app.removeVisit(visit) } }
                    .accessibilityIdentifier("photo-delete")
            }
        } label: {
            ViewerCircle(symbol: savedPhoto == photo.id ? "checkmark" : "ellipsis").swapsSymbol(savedPhoto)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More about this photo")
        .accessibilityValue(savedPhoto == photo.id ? "Saved to Photos" : "")
        .accessibilityIdentifier("photo-more")
    }

    /// The page's own message lies under the viewer, so the button says it.
    private func save(_ photo: ViewedPhoto) {
        Task {
            guard await app.saveToPhotos(photo.moment) else { return }
            savedPhoto = photo.id
            try? await Task.sleep(for: .seconds(1.6))
            if savedPhoto == photo.id { savedPhoto = nil }
        }
    }

    /// The photo in front as its visit is now. One that is gone closes the viewer,
    /// but never from under the visit's page: its Undo is there.
    private func refresh() async {
        guard openVisit == nil, let photo = front, let visit = photo.handedOn, let journal = app.journal else { return }
        // A file that can't be read now says nothing about the photo.
        guard let rows = try? await journal.rows(of: [visit]) else { return }
        guard let row = rows.first, let moment = row.visit.moment else { return dismiss() }
        var next = photo
        next.moment = moment
        next.place = row.placeName
        next.time = row.visit.shownStart
        next.note = row.visit.note
        next.area = row.place?.neighbourhood
        if next != photo { changed[photo.id] = next }
    }
}

private extension View {
    /// The visit's page over its photo. The photo is read again once the page has closed.
    func visitSheetOverPhoto(_ visit: Binding<VisitRef?>, closed: @escaping () -> Void) -> some View {
        sheet(item: visit, onDismiss: closed) { ref in
            NavigationStack { VisitPage(visitID: ref.id, isSheet: true) }
        }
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
    var pull: PhotoPull
    var leave: (@escaping () -> Void) -> Void
    /// A place only the friend has, which the user's map can't show.
    var showSpot: (SharedSpot) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.photoActions) private var actions
    /// The friend's visit as it is now.
    @State private var item: FeedItem?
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
            .followsPull(pull, isInFront: isInFront)
            // Larger, or drawn away, it covers what stands around it.
            .zIndex(1)
            HStack(spacing: Space.small) {
                lines
                if photo.author != nil, let actions {
                    actions.view(photo, leave)
                } else if let item = item ?? photo.item {
                    VisitActions(item: item, place: photo.place)
                }
            }
            .padding(.horizontal, Space.small)
            .opacity(isZoomed && isInFront ? 0 : 1)
            .allowsHitTesting(!isZoomed)
            .accessibilityHidden(isZoomed)
            .motion(Motion.fade, value: isZoomed)
            .fadesWithPull(pull)
        }
        .padding(.horizontal, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: app.social.revision) {
            if let shown = photo.item { item = await app.social.item(shown.id) ?? item }
        }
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
        // Of two buttons only the first would be read.
        .accessibilityLabel((
            [photo.place, app.photoTime(photo.time), photo.person, photo.note, photo.area, app.showsAmountsOutsideMoney ? photo.amount : nil] as [String?]
        ).compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier("photo-lines")
    }

    private var facts: some View {
        // The amount was read when the photo opened, and Money may have locked since.
        Facts([photo.person, photo.note, photo.area, app.showsAmountsOutsideMoney ? photo.amount : nil]).type(.sub).frame(maxWidth: .infinity, alignment: .leading)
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
