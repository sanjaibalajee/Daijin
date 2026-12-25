#if DEBUG
import DaijinCore
import SwiftUI

/// The two lines other screens will show, on a page of their own, until they
/// stand on the place's sheet and the visit's page. Debug builds only:
/// `-startTab friends -friendsScreen lines`.
struct FriendsLinesPage: View {
    @Environment(AppModel.self) private var app
    @State private var places: [Place] = []
    @State private var visits: [Visit] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                ForEach(places) { place in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(place.name).fontWeight(.semibold)
                        BothBeenHere(place: place, isVisited: visits.contains { $0.placeID == place.id })
                    }
                }
                ForEach(visits.prefix(8)) { visit in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(visit.note).fontWeight(.semibold)
                        SharingLine(visit: visit)
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.page)
        }
        .background(Color.ground)
        .task {
            places = (try? await app.journal?.places()) ?? []
            visits = ((try? await app.journal?.visits()) ?? []).filter { $0.moment != nil }
        }
    }
}
#endif
