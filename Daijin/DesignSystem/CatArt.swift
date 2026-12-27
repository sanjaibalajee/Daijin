import DaijinCore
import SwiftUI

/// A drawing of the cat, by its name in `Assets.xcassets/Cat`. Sitting art is
/// cut to the same frame, so one can take the place of another. Scenes are wider.
enum CatArt: String, CaseIterable {
    case sit, peek

    // One thing at a time.
    case love = "pose-love", confused = "pose-confused", sulk = "pose-sulk"
    case napping = "pose-sleep-back", wave = "pose-wave", letter = "pose-letter", unplugged = "pose-unplugged"
    case cake = "pose-cake", dosa = "pose-dosa", map = "pose-map", binoculars = "pose-binoculars"
    case magnifier = "pose-magnifier", umbrella = "pose-umbrella"
    case receipt = "pose-receipt", key = "pose-key", camera = "pose-camera", stretch = "pose-stretch"
    case happy = "pose-happy", proud = "pose-proud", shy = "pose-shy", sad = "pose-sad", surprised = "pose-surprised"
    case pin = "pose-pin", wallet = "pose-wallet", earmuffs = "pose-earmuffs"
    // What there is to eat and drink.
    case biryani = "pose-biryani", paniPuri = "pose-pani-puri", thali = "pose-thali", samosa = "pose-samosa"
    case iceCream = "pose-ice-cream", mango = "pose-mango", chai = "pose-chai", juice = "pose-juice"
    // Days of the year.
    case diya = "pose-diya", colours = "pose-colours", starLantern = "pose-star-lantern", partyHat = "pose-party-hat"
    case paperBoat = "pose-paper-boat", cricket = "pose-cricket"
    // Nothing found, a picture that failed, and what is gone.
    case plate = "pose-plate", tornPhoto = "pose-torn-photo", emptyBox = "pose-empty-box"

    // The cat somewhere.
    case welcome = "scene-welcome", chennai = "scene-chennai", bengaluru = "scene-bengaluru", ready = "scene-ready"
    case mumbai = "scene-mumbai", kochi = "scene-kochi", hyderabad = "scene-hyderabad", mysuru = "scene-mysuru"
    case goa = "scene-goa", pondicherry = "scene-pondicherry", delhi = "scene-delhi", kolkata = "scene-kolkata"
    case jaipur = "scene-jaipur", hills = "scene-hills"
    case adult = "scene-adult", privacy = "scene-privacy", goodbye = "scene-goodbye", invite = "scene-invite"
    case friendsEmpty = "scene-friends-empty", friendsTwo = "scene-friends-two", friendsMany = "scene-friends-many"
    case pickPlaces = "scene-pick-places", cameraFirst = "scene-camera-first", anyTown = "scene-any-town"
    case trip = "scene-trip", noTrips = "scene-no-trips", table = "scene-table", closeFriends = "scene-close-friends"
    case backup = "scene-backup", quiet = "scene-quiet", help = "scene-help"

    /// The cat in this town, or in an ordinary street.
    init(in town: Town.ID) {
        let name = town.rawValue.hasPrefix("IN/") ? String(town.rawValue.dropFirst(3)) : ""
        self = Self.towns[name] ?? (StampArt(town) == .hills ? .hills : .anyTown)
    }

    /// By the names in `Resources/Places/towns.tsv`.
    private static let towns: [String: CatArt] = [
        "Chennai": .chennai, "Bengaluru": .bengaluru, "Mumbai": .mumbai, "Kochi": .kochi, "Hyderabad": .hyderabad, "Mysuru": .mysuru,
        "Goa": .goa, "Pondicherry": .pondicherry, "Delhi": .delhi, "Kolkata": .kolkata, "Jaipur": .jaipur,
    ]

    func image(isBlinking: Bool = false) -> Image {
        switch self {
        case .sit: Image(isBlinking ? .Cat.sitBlink : .Cat.sit)
        case .peek: Image(isBlinking ? .Cat.peekBlink : .Cat.peek)
        default: Image("Cat/" + rawValue)
        }
    }

    /// Where a code fits on the card in `invite`, as shares of the picture.
    static let inviteCard = (center: UnitPoint(x: 0.4758, y: 0.6475), side: CGFloat(0.375))
}

/// A rubber stamp cut by hand, in the ink of the page.
enum StampArt: String, CaseIterable {
    case first = "stamp-first-visit", regular = "stamp-regular", coffee = "stamp-coffee", bakery = "stamp-bakery"
    case dessert = "stamp-dessert", restaurant = "stamp-restaurant", night = "stamp-night"
    case rain = "stamp-rain"
    case margazhi = "stamp-margazhi", pongal = "stamp-pongal", mango = "stamp-mango", rajyotsava = "stamp-rajyotsava"
    // A town's own, and four for all the others.
    case goa = "stamp-goa", pondicherry = "stamp-pondicherry", chennai = "stamp-chennai", bengaluru = "stamp-bengaluru"
    case mumbai = "stamp-mumbai", kochi = "stamp-kochi", hyderabad = "stamp-hyderabad", mysuru = "stamp-mysuru"
    case coast = "stamp-coast", hills = "stamp-hills", oldTown = "stamp-old-town", city = "stamp-city"

    init(_ season: Season) {
        self = switch season {
        case .monsoon: .rain
        case .margazhi: .margazhi
        case .pongal: .pongal
        case .mango: .mango
        case .rajyotsava: .rajyotsava
        }
    }

    init(_ town: Town.ID) {
        let name = town.rawValue
        self = name.hasPrefix("IN/") ? Self.towns[String(name.dropFirst(3))] ?? .city : .city
    }

    /// By the names in `Resources/Places/towns.tsv`.
    private static let towns: [String: StampArt] = {
        var towns: [String: StampArt] = [
            "Goa": .goa, "Pondicherry": .pondicherry, "Chennai": .chennai, "Bengaluru": .bengaluru,
            "Mumbai": .mumbai, "Kochi": .kochi, "Hyderabad": .hyderabad, "Mysuru": .mysuru,
        ]
        for name in [
            "Alleppey", "Daman", "Diu", "Gokarna", "Mahabalipuram", "Mangaluru", "Port Blair", "Puri", "Thiruvananthapuram", "Udupi", "Varkala", "Visakhapatnam",
        ] { towns[name] = .coast }
        for name in [
            "Chikmagalur", "Coonoor", "Coorg", "Darjeeling", "Gangtok", "Kodaikanal", "Leh", "Lonavala", "Mahabaleshwar", "Manali", "Munnar",
            "Mussoorie", "Naini Tal", "Ooty", "Panchgani", "Rishikesh", "Shimla", "Yercaud",
        ] { towns[name] = .hills }
        for name in [
            "Agra", "Amritsar", "Hampi", "Jaipur", "Jaisalmer", "Jodhpur", "Madurai", "Pushkar", "Thanjavur", "Udaipur", "Varanasi",
        ] { towns[name] = .oldTown }
        return towns
    }()

    init(_ category: PlaceCategory) {
        self = switch category {
        case .cafe: .coffee
        case .bakery: .bakery
        case .dessert: .dessert
        case .restaurant: .restaurant
        case .bar, .brewery: .night
        case .other: .first
        }
    }

    var image: Image { Image("Cat/" + rawValue).renderingMode(.template) }
}

/// A town's stamp beside its name, set down a little askew and always the same way.
struct TownStamp: View {
    var town: Town.ID
    var width: CGFloat

    var body: some View {
        StampArt(town).image
            .resizable()
            .scaledToFit()
            .foregroundStyle(StampArt(town).ink.color)
            .frame(maxWidth: width)
            .rotationEffect(.degrees(Double(town.rawValue.count * 7 % 17) - 8))
            .accessibilityHidden(true)
    }
}

/// The cat doing something: numbered drawings, one after the other. What isn't
/// a loop holds its last drawing for a while and then goes again; a tap starts
/// it at once. With Reduce Motion it is one still drawing.
struct CatMotion: View {
    enum Clip: String, CaseIterable {
        case tail, sleep, walk, hello, wake, search, eat, jump, heart, dance, stamp, yawn
        case lookAround = "look-around", sipCoffee = "sip-coffee", takePhoto = "take-photo", chaseTail = "chase-tail"

        var frames: Int { self == .walk ? 8 : 6 }

        var framesPerSecond: Double {
            switch self {
            case .walk, .hello, .jump, .chaseTail: 10
            case .tail, .wake, .search, .eat, .dance: 8
            case .sipCoffee, .heart, .takePhoto: 7
            case .lookAround, .stamp, .yawn: 6
            case .sleep: 5
            }
        }

        /// How long the last drawing stays before it all starts again.
        var rest: TimeInterval {
            switch self {
            case .tail, .lookAround, .sipCoffee: 1.2
            case .search, .eat: 0.6
            case .hello: 3
            case .jump, .heart, .takePhoto, .stamp, .chaseTail: 2
            case .wake, .yawn: 5
            case .sleep, .walk, .dance: 0
            }
        }

        /// The one that says it standing still.
        var still: Int {
            switch self {
            case .hello: 2
            case .search, .yawn: 4
            case .stamp: 6
            case .dance: 2
            case .heart: 3
            default: 1
            }
        }

        func frame(at time: TimeInterval) -> Int {
            let moment = max(time, 0).truncatingRemainder(dividingBy: Double(frames) / framesPerSecond + rest)
            return min(Int(moment * framesPerSecond), frames - 1) + 1
        }

        func image(_ frame: Int) -> Image { Image(String(format: "Cat/%@-%02d", rawValue, frame)) }
    }

    var clip: Clip
    @State private var start = Date.now.timeIntervalSinceReferenceDate + 0.4
    @State private var pokes = 0

    init(_ clip: Clip) { self.clip = clip }

    var body: some View {
        Living(framesPerSecond: clip.framesPerSecond) { moment in
            clip.image(moment.map { clip.frame(at: $0 - start) } ?? clip.still)
                .resizable()
                .scaledToFit()
        }
        .onTapGesture {
            start = Date.now.timeIntervalSinceReferenceDate
            pokes += 1
        }
        .sensoryFeedback(Haptic.cat, trigger: pokes)
        .accessibilityHidden(true)
    }
}

/// An empty page: the cat and one line.
struct CatNote<Art: View>: View {
    var line: String
    var width: CGFloat = 156
    @ViewBuilder var art: Art

    var body: some View {
        VStack(spacing: Space.medium) {
            art.frame(maxWidth: width)
            Text(line)
                .foregroundStyle(Color.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.page)
    }
}

extension CatNote where Art == CatView {
    init(_ line: String, _ art: CatArt, width: CGFloat = 156) {
        self.init(line: line, width: width) { CatView(pose: art) }
    }
}

extension CatNote where Art == CatMotion {
    init(_ line: String, _ clip: CatMotion.Clip, width: CGFloat = 156) {
        self.init(line: line, width: width) { CatMotion(clip) }
    }
}
