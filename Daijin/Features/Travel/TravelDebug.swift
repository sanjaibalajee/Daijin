#if DEBUG
import DaijinCore
import SwiftUI

/// Debug launch arguments for looking at a travel page without tapping there,
/// all from the profile (`-mapSheet profile`): `-profilePage cities|town|trips|trip|tripshare|tripedit|tripmap|townmap|homes`,
/// `-travelTown Goa` (which town, else the newest away), `-travelTrip Goa` (the trip with that in its name, else the newest).
/// `-journalEnd 1` starts a trip at its end. `-mapTown Goa` opens the map there.
enum TravelDebug {
    static let pages: Set<String> = ["cities", "town", "trips", "trip", "tripshare", "tripedit", "tripmap", "townmap", "homes"]
    private static var sheet: String?
    private static var opensMap = false

    static var town: String? { UserDefaults.standard.string(forKey: "travelTown") }
    static var trip: String? { UserDefaults.standard.string(forKey: "travelTrip") }
    static var mapTown: String? { UserDefaults.standard.string(forKey: "mapTown") }

    /// What the page should open by itself, once.
    static func prepare(_ page: String) {
        sheet = page == "tripshare" ? "share" : page == "tripedit" ? "edit" : nil
        opensMap = page == "tripmap" || page == "townmap"
    }

    static func takesSheet() -> String? {
        defer { sheet = nil }
        return sheet
    }

    static func takesMap() -> Bool {
        defer { opensMap = false }
        return opensMap
    }
}

/// The page asked for, once the travels are known.
struct TravelDebugPage: View {
    var page: String
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var travels: Travels?

    var body: some View {
        // A stack, because an empty group never starts its task.
        ZStack {
            switch page {
            case "cities": CitiesView(close: close)
            case "trips": CitiesView(showing: .trips, close: close)
            case "homes": HomeTownsView()
            case "town", "townmap": if let town { TownView(id: town.id, close: close) }
            default: if let trip { TripView(id: trip.id, close: close) }
            }
        }
        .task {
            TravelDebug.prepare(page)
            travels = try? await app.travels()
        }
    }

    private var town: Town? {
        let towns = travels?.away.map(\.town) ?? []
        return towns.first { $0.name == TravelDebug.town } ?? travels?.towns.map(\.town).first { $0.name == TravelDebug.town } ?? towns.first
    }

    private var trip: Trip? {
        let trips = travels?.trips ?? []
        return trips.first { trip in TravelDebug.trip.map { trip.name.contains($0) } ?? false } ?? trips.first
    }
}
#endif
