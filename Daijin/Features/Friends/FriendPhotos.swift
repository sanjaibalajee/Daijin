import DaijinCore
import SwiftUI

/// Friends' photos, three to a row, each with whose it is under it. One opens
/// in the viewer, where the others are a swipe away.
struct FriendPhotos: View {
    var items: [FeedItem]
    var identifier = "friends-photo"
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    var body: some View {
        let all = app.viewed(items)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half, alignment: .top), count: 3), spacing: Space.small) {
            ForEach(all) { photo in
                Button { viewing = PhotoViewing(photos: all, first: photo.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                            .photoSource(photo.id, in: photos)
                        Text(photo.author?.firstName ?? "You").type(.sub).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(photo.person ?? "Your") photo, \(photo.time.formatted(.dateTime.day().month(.wide)))")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the photo")
                .accessibilityIdentifier(identifier)
                .fades()
            }
        }
        .motion(Motion.move, value: all.map(\.id))
        .photoViewer($viewing, in: photos)
    }
}

/// "At the same table", on the page of one of the user's own visits: what
/// friends shared who were there at the time. Nothing until they have.
struct SameTableSection: View {
    var visit: Visit
    var place: Place?
    @Environment(AppModel.self) private var app
    @State private var items: [FeedItem] = []

    private struct Key: Equatable {
        var visit: Visit.ID
        var startedAt: Date
        var place: Place?
        var revision: Int
    }

    var body: some View {
        // The stack is there before the photos are, for the task to run.
        VStack(alignment: .leading, spacing: 0) {
            if !items.isEmpty {
                Text("At the same table")
                    .fontWeight(.semibold)
                    .frame(minHeight: Row.target)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("same-table")
                FriendPhotos(items: items, identifier: "same-table-photo")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, items.isEmpty ? 0 : Space.small)
        .motion(Motion.fade, value: items.isEmpty)
        .task(id: Key(visit: visit.id, startedAt: visit.startedAt, place: place, revision: app.social.revision)) {
            items = if let place { await app.social.table(of: visit, at: place) } else { [] }
        }
    }
}
