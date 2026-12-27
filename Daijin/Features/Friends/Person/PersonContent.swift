import DaijinCore
import Foundation
import MapKit

/// One visit with everything its row prints, so that a row has nothing to work out while the page scrolls.
struct PersonVisit: Identifiable {
    var item: FeedItem
    var photo: ViewedPhoto?
    var spot: SharedSpot
    var facts: SpotFacts
    /// "Tuesday, 9:14 AM", "13 Dec"
    var time: String
    var town: Town.ID?

    var id: SharedVisit.ID { item.id }
}

/// One of their places, with their visits to it.
struct PersonPlace: Identifiable {
    var place: FriendPlace
    var spot: SharedSpot
    var facts: SpotFacts
    var town: Town.ID?
    /// Newest first.
    var visits: [PersonVisit]
    /// The user has been there as well.
    var isKnown: Bool

    var id: SharedPlace.ID { place.id }
    /// "3 visits", or where it is after a single one.
    var detail: String? { place.visitCount > 1 ? Counted.visits(place.visitCount) : facts.area }
    var photos: [ViewedPhoto] { visits.compactMap(\.photo) }
}

/// Some days away, as a spread in their journal and as a page of its own.
struct PersonTrip: Identifiable {
    struct Day: Identifiable {
        var id: Date
        /// "Day 1 · Goa"
        var title: String
        var visits: [PersonVisit]
    }

    var trip: Trip
    /// "4 days", "12 – 15 Nov", "4 places"
    var facts: [String]
    var days: [Day]
    var photos: [ViewedPhoto]
    /// The user was in the same town on one of the days.
    var hasMe: Bool

    var id: String { trip.id }
    var visits: [PersonVisit] { days.flatMap(\.visits) }
}

struct PersonTown: Identifiable {
    var page: TownPage
    /// "2 trips", "9 places", "Dec 2026"
    var facts: [String]
    /// How many of the places the user has been to as well.
    var knownCount: Int
    var photos: [ViewedPhoto]
    /// The most visited first.
    var places: [PersonPlace]
    var trips: [PersonTrip]

    var id: Town.ID { page.id }
    var name: String { page.town.name }
}

/// A dot on the map over their name: a town, or a place while they have shared only one town.
struct PersonDot: Identifiable {
    var id: String
    /// Of a town. A place goes without: there the names would lie on each other.
    var name = ""
    var coordinate: Coordinate
    /// The user knows it too.
    var isKnown: Bool
    var placeCount: Int
}

/// What stands in the Journal, one after the other. The rhythm is one large photo, then two pairs.
enum PersonPart: Identifiable {
    case month(Date, String)
    case large(PersonVisit)
    case pair(PersonVisit, PersonVisit)
    /// A visit without a photo.
    case line(PersonVisit)
    case trip(PersonTrip)

    var id: String {
        switch self {
        case .month(let start, _): "month.\(start.timeIntervalSinceReferenceDate)"
        case .large(let visit), .pair(let visit, _), .line(let visit): visit.id.rawValue
        case .trip(let trip): "trip.\(trip.id)"
        }
    }

    var photos: [ViewedPhoto] {
        switch self {
        case .month, .line: []
        case .large(let visit): [visit.photo].compactMap(\.self)
        case .pair(let one, let other): [one.photo, other.photo].compactMap(\.self)
        case .trip(let trip): trip.photos
        }
    }

    /// The visits of some days, newest first, laid out.
    static func rows(of visits: [PersonVisit]) -> [PersonPart] {
        var rows: [PersonPart] = [], index = 0, beat = 0
        while index < visits.count {
            let visit = visits[index]
            guard visit.photo != nil else {
                rows.append(.line(visit))
                index += 1
                continue
            }
            if beat % 3 != 0, index + 1 < visits.count, visits[index + 1].photo != nil {
                rows.append(.pair(visit, visits[index + 1]))
                index += 2
            } else {
                rows.append(.large(visit))
                index += 1
            }
            beat += 1
        }
        return rows
    }
}

/// What the user and the friend have to do with each other.
struct PersonTogether {
    struct Table: Identifiable {
        var id: SharedVisit.ID
        var name: String
        var time: String
        var spot: SharedSpot
        var photos: [ViewedPhoto]
    }

    var plans: [PlanItem] = []
    var notes: [NoteItem] = []
    var wants: [SharedWant] = []
    var tables: [Table] = []
    var bothGoBack: [PersonPlace] = []
    var newToMe: [PersonPlace] = []

    var isEmpty: Bool { plans.isEmpty && notes.isEmpty && wants.isEmpty && tables.isEmpty && bothGoBack.isEmpty && newToMe.isEmpty }
}

/// Everything on one person's page, worked out once after each read and never in a view.
struct PersonContent {
    var page: FriendPage
    var isMe: Bool
    var rows: [PersonPart]
    /// Every photo, newest first.
    var photos: [ViewedPhoto]
    /// The row of the Journal a photo is in, for the way back out of the viewer.
    var rowOfPhoto: [Visit.ID: String]
    var trips: [PersonTrip]
    /// Those away from home by country, the latest first, then home.
    var countries: [Country]
    var places: [PersonPlace]
    var dots: [PersonDot]
    var together: PersonTogether
    var favourites: [TogetherPlace]
    /// Their own photo of each favourite.
    var faces: [SharedPlace.ID: Moment]
    /// "Friends since March", "4 cities", "23 places"
    var summary: [String]

    struct Country: Identifiable {
        var id: String
        /// `nil` while they have been to one country, which then needs no name.
        var name: String?
        var towns: [PersonTown]
    }

    var towns: [PersonTown] { countries.flatMap(\.towns) }
    func trip(_ id: Trip.ID) -> PersonTrip? { trips.first { $0.id == id } }
    func town(_ id: Town.ID) -> PersonTown? { towns.first { $0.id == id } }
}

extension AppModel {
    /// Reads and works out a person's page. `nil` for someone this iPhone holds nothing of.
    func person(_ id: SocialProfile.ID) async -> PersonContent? {
        let isMe = social.isMe(id)
        guard let page = isMe ? await social.ownPage() : await social.page(of: id) else { return nil }
        let theirs = await travels(of: page), mine = isMe ? Travels.none : (try? await travels()) ?? .none
        let pins = isMe ? [] : (try? await journal?.mapPins()) ?? []
        let moments = await social.journalMoments()
        let own = isMe ? [] : await social.ownVisible()
        let favourites = await social.favourites(of: id)
        guard !Task.isCancelled else { return nil }

        // A name and an area are looked up once for each place, not for each visit.
        var known: [SharedPlace.ID: SpotFacts] = [:]
        func facts(_ spot: SharedSpot, _ place: SharedPlace.ID) -> SpotFacts {
            if let facts = known[place] { return facts }
            let facts = social.facts(spot)
            known[place] = facts
            return facts
        }
        let townOf = Dictionary(theirs.towns.flatMap { town in town.stops.map { ($0.id, town.id) } }, uniquingKeysWith: { first, _ in first })
        let photos = Dictionary((viewed(page.visits) + viewed(own)).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func photo(of item: FeedItem) -> ViewedPhoto? {
            guard var photo = photos[item.photoID] else { return nil }
            // The user's own picture is in the journal, also where the server has none.
            if social.isMine(item), let moment = moments[item.id] { photo.moment = moment }
            return photo
        }

        let visits = page.visits.map { item in
            let spot = SharedSpot(item)
            return PersonVisit(
                item: item, photo: photo(of: item), spot: spot, facts: facts(spot, item.place.id), time: friendlyTime(item.visit.visitedAt), town: townOf[item.id.rawValue]
            )
        }
        let visitByID = Dictionary(visits.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        let visitsByPlace = Dictionary(grouping: visits, by: \.item.place.id)
        let common = InCommon(theirs: page.places, mine: pins), new = Set(common.newToMe.map(\.id))
        let places = page.places.map { place in
            let spot = SharedSpot(place), here = visitsByPlace[place.id] ?? []
            return PersonPlace(
                place: place, spot: spot, facts: facts(spot, place.id), town: here.lazy.compactMap(\.town).first, visits: here, isKnown: !isMe && !new.contains(place.id)
            )
        }
        let placeByID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let trips = theirs.trips.map { trip in
            let days = trip.days.map { day in
                PersonTrip.Day(
                    id: day.date, title: "Day \(day.number) · \(day.towns.map(\.name).formatted(.list(type: .and)))", visits: day.stops.compactMap { visitByID[$0.id] }
                )
            }
            return PersonTrip(
                trip: trip, facts: [trip.dayCount == 1 ? "1 day" : "\(trip.dayCount) days", dates(of: trip), Counted.places(trip.placeCount)], days: days,
                photos: days.flatMap(\.visits).compactMap(\.photo), hasMe: mine.trips.contains { $0.meets(trip) }
            )
        }
        let tripByID = Dictionary(trips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let towns = theirs.towns.map { town in
            let there = trips.filter { $0.trip.towns.contains { $0.id == town.id } }
            return PersonTown(
                page: town,
                facts: ([
                    town.isHome ? "Home" : there.isEmpty ? nil : there.count == 1 ? "1 trip" : "\(there.count) trips", Counted.places(town.placeCount),
                    town.lastAt.formatted(.dateTime.month(.abbreviated).year()),
                ] as [String?]).compactMap(\.self),
                knownCount: places.count { $0.town == town.id && $0.isKnown },
                photos: town.stops.compactMap { visitByID[$0.id]?.photo },
                places: places.filter { $0.town == town.id }.sorted { ($1.place.visitCount, $1.place.lastVisitAt) < ($0.place.visitCount, $0.place.lastVisitAt) },
                trips: there
            )
        }

        var rows: [PersonPart] = []
        for month in FriendJournal(visits: page.visits, trips: theirs.trips, calendar: calendar).months {
            let isThisYear = calendar.isDate(month.start, equalTo: now, toGranularity: .year)
            rows.append(.month(month.start, month.start.formatted(isThisYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())))
            for chapter in month.chapters {
                switch chapter {
                case .days(let items): rows += PersonPart.rows(of: items.compactMap { visitByID[$0.id.rawValue] })
                case .trip(let trip, _): if let trip = tripByID[trip.id] { rows.append(.trip(trip)) }
                }
            }
        }

        var together = PersonTogether()
        if !isMe {
            together.plans = social.plans.filter { plan in plan.people.contains { $0.id == id } }
            together.notes = (social.notes.sealed + social.notes.opened + social.notes.left).filter { $0.person.id == id }
            together.wants = TogetherLines.open(social.sharedWants, plans: social.plans).filter { want in want.friends.contains { $0.id == id } }
            together.tables = FeedGroup.shared(page.visits, with: own, asOf: social.clock).map { group in
                let first = group.items[0], spot = SharedSpot(first)
                return .init(
                    id: group.id, name: facts(spot, first.place.id).name, time: friendlyTime(first.visit.visitedAt), spot: spot, photos: group.items.compactMap(photo)
                )
            }
            together.bothGoBack = common.bothGoBack.compactMap { placeByID[$0.id] }
            together.newToMe = common.newToMe.compactMap { placeByID[$0.id] }
        }

        let myTowns = Set(mine.towns.map(\.id))
        return PersonContent(
            page: page, isMe: isMe, rows: rows, photos: visits.compactMap(\.photo),
            rowOfPhoto: Dictionary(rows.flatMap { row in row.photos.map { ($0.id, row.id) } }, uniquingKeysWith: { first, _ in first }), trips: trips,
            countries: Self.countries(towns), places: places, dots: Self.dots(towns, places, known: myTowns), together: together, favourites: favourites,
            faces: Dictionary(
                favourites.compactMap { spot in
                    // Where they shared no photo, the user's own of the place.
                    (visits.first { $0.photo != nil && TogetherPlace($0.item).isSame(as: spot) }?.photo
                        ?? own.first { TogetherPlace($0).isSame(as: spot) && photo(of: $0) != nil }.flatMap(photo)).map { (spot.place.id, $0.moment) }
                }, uniquingKeysWith: { first, _ in first }
            ),
            summary: ([
                isMe ? nil : page.friendship.map { "Friends since \(since($0.acceptedAt ?? $0.createdAt))" },
                towns.isEmpty ? nil : towns.count == 1 ? "1 city" : "\(towns.count) cities", places.isEmpty ? nil : Counted.places(places.count),
                together.newToMe.isEmpty ? nil : "\(together.newToMe.count) new to you",
            ] as [String?]).compactMap(\.self)
        )
    }

    /// "March", with the year once it isn't this one.
    private func monthOf(_ date: Date) -> String {
        date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    /// "12 – 15 Nov", with the year once it isn't this one.
    private func dates(of trip: Trip) -> String {
        var format = Date.IntervalFormatStyle().day().month(.abbreviated)
        let isThisYear = calendar.isDate(trip.end, equalTo: now, toGranularity: .year)
        if !isThisYear { format = format.year() }
        guard !calendar.isDate(trip.start, inSameDayAs: trip.end) else {
            let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
            return trip.start.formatted(isThisYear ? day : day.year())
        }
        return (trip.start..<trip.end).formatted(format)
    }

    /// Countries as they were last visited, once there is more than one. Home comes last, whichever country it is in.
    private static func countries(_ towns: [PersonTown]) -> [PersonContent.Country] {
        let away = towns.filter { !$0.page.isHome }, home = towns.filter(\.page.isHome)
        let isAbroad = Set(towns.map(\.page.town.country)).count > 1
        var all: [PersonContent.Country] = []
        for town in away {
            let code = isAbroad ? town.page.town.country : ""
            if let index = all.firstIndex(where: { $0.id == code }) {
                all[index].towns.append(town)
            } else {
                all.append(.init(id: code, name: isAbroad ? Locale.current.localizedString(forRegionCode: code) ?? code : nil, towns: [town]))
            }
        }
        if !home.isEmpty { all.append(.init(id: "home", name: isAbroad ? "Home" : nil, towns: home)) }
        return all
    }

    /// Their towns, or while they have shared only one, its places: a single dot says little.
    private static func dots(_ towns: [PersonTown], _ places: [PersonPlace], known: Set<Town.ID>) -> [PersonDot] {
        if towns.count > 1 {
            return towns.map { town in
                PersonDot(id: town.id.rawValue, name: town.name, coordinate: town.page.town.centre, isKnown: known.contains(town.id), placeCount: town.page.placeCount)
            }
        }
        return places.compactMap { place in
            place.facts.coordinate.map { PersonDot(id: place.id.rawValue, coordinate: $0, isKnown: place.isKnown, placeCount: 1) }
        }
    }
}
