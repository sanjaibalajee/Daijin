import DaijinCore
import SwiftUI

/// Their visits by month, newest first, with days away as one spread each. Each
/// row is a view of its own in the page's lazy stack: with hundreds of visits
/// only those on screen are built.
struct PersonJournal: View {
    var content: PersonContent
    var photos: Namespace.ID
    var open: (Visit.ID) -> Void
    var show: (SharedSpot) -> Void
    var openTrip: (Trip.ID) -> Void

    var body: some View {
        if content.rows.isEmpty {
            PersonNote(line: content.isMe ? "Friends see nothing of yours yet" : "\(content.page.profile.firstName) hasn’t shared a visit yet", art: content.isMe ? .privacy : .camera, identifier: "person-journal-empty")
        } else {
            ForEach(content.rows) { part in
                PersonPartView(part: part, isMe: content.isMe, photos: photos, open: open, show: show, openTrip: openTrip).inPage()
            }
        }
    }
}

/// An empty page of a profile, in the middle of what is left of the screen.
struct PersonNote: View {
    var line: String
    var art: CatArt
    var identifier: String

    var body: some View {
        CatNote(line, art, width: 180)
            .padding(.vertical, Space.extraLarge)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
    }
}

/// One stretch of a journal: a month's name, one large photo, two beside each
/// other, a visit without a photo, or a trip.
struct PersonPartView: View {
    var part: PersonPart
    var isMe: Bool
    var photos: Namespace.ID
    var open: (Visit.ID) -> Void
    var show: (SharedSpot) -> Void
    var openTrip: (Trip.ID) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch part {
        case .month(_, let name):
            Text(name)
                .type(.title)
                .padding(.top, Space.small)
                .padding(.bottom, Space.row)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("person-month")
        case .large(let visit):
            cell(visit, isLarge: true).padding(.bottom, Space.large)
        case .pair(let one, let other):
            // Beside each other large words would have no room.
            let isLarge = typeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.large)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.small))
            layout {
                cell(one, isLarge: isLarge)
                cell(other, isLarge: isLarge)
            }
            .padding(.bottom, Space.large)
        case .line(let visit):
            cell(visit, isLarge: true).padding(.bottom, Space.large)
        case .trip(let trip):
            PersonTripSpread(trip: trip, photos: photos) { openTrip(trip.id) }.padding(.vertical, Space.medium)
        }
    }

    private func cell(_ visit: PersonVisit, isLarge: Bool) -> some View {
        PersonVisitCell(visit: visit, isMe: isMe, isLarge: isLarge, photos: photos, open: open, show: show)
    }
}

/// One visit: the photo and its two lines, and, where there is room, what can be said to it.
private struct PersonVisitCell: View {
    var visit: PersonVisit
    var isMe: Bool
    var isLarge: Bool
    var photos: Namespace.ID
    var open: (Visit.ID) -> Void
    var show: (SharedSpot) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            if let photo = visit.photo {
                Button { open(photo.id) } label: { MomentPhoto(moment: photo.moment, place: visit.facts.name) }
                    .buttonStyle(.plain)
                    .photoSource(photo.id, in: photos)
                    .accessibilityLabel("Photo, \(visit.facts.name), \(visit.time)")
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("person-photo")
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.small))
            layout {
                Button { show(visit.spot) } label: {
                    if isLarge {
                        VisitLines(name: visit.facts.name, time: visit.time, detail: [visit.item.visit.note, visit.facts.area])
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(visit.facts.name).fontWeight(.semibold).lineLimit(1)
                            Text(visit.time).type(.sub).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("person-visit")
                if isLarge, !isMe {
                    VisitActions(item: visit.item, place: visit.facts.name)
                        .padding(typeSize.isAccessibilitySize ? .leading : .trailing, -9)
                        .padding(.top, -3)
                }
            }
        }
        .task(id: visit.spot.appleID) { await app.social.lookUp(visit.spot.appleID) }
    }
}
