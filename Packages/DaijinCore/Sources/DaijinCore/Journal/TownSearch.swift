import Foundation

extension TownAtlas {
    /// Towns whose name, or a word of it, begins with what was typed. Those that
    /// begin with it come first, then those in `country`, then the wider ones.
    /// An Indian town is found by its older name too: "Bangalore" is Bengaluru.
    public func towns(matching typed: String, country: String? = nil, limit: Int = 20) -> [Town] {
        Self.search(typed, among: towns, country: country, limit: limit)
    }

    /// The towns of one country only: those that match what was typed, or all of
    /// them, the big cities first and the rest by name.
    public func towns(in country: String, matching typed: String = "") -> [Town] {
        let there = towns.filter { $0.country == country }
        guard PlainText.line(typed).isEmpty else { return Self.search(typed, among: there, country: country, limit: 20) }
        let big = country == "IN" ? Self.bigCities.compactMap { name in there.first { $0.name == name } } : []
        return big + there.filter { !big.contains($0) }.sorted()
    }

    private static func search(_ typed: String, among towns: [Town], country: String?, limit: Int) -> [Town] {
        let asked = PlainText.folded(PlainText.line(typed))
        guard !asked.isEmpty else { return [] }
        let found = towns.compactMap { town -> (town: Town, begins: Bool)? in
            let name = PlainText.folded(town.name)
            if name.hasPrefix(asked) { return (town, true) }
            if town.country == "IN", foldedNames[town.name]?.contains(where: { $0.hasPrefix(asked) }) == true { return (town, true) }
            return name.contains(" \(asked)") ? (town, false) : nil
        }
        func rank(_ found: (town: Town, begins: Bool)) -> (Int, Int, Double) {
            (found.begins ? 0 : 1, found.town.country == country ? 0 : 1, -found.town.reach)
        }
        return found.sorted { one, other in
            let first = rank(one), second = rank(other)
            return first == second ? one.town < other.town : first < second
        }
        .prefix(limit).map(\.town)
    }

    /// Offered before anything is typed.
    private static let bigCities = ["Bengaluru", "Chennai", "Mumbai", "Delhi", "Hyderabad", "Kolkata", "Pune", "Ahmedabad", "Kochi", "Jaipur", "Coimbatore", "Goa"]

    /// What people still type, or type already, for a town of the list.
    private static let oldNames: [String: [String]] = [
        "Bengaluru": ["Bangalore"],
        "Mumbai": ["Bombay"],
        "Chennai": ["Madras"],
        "Kolkata": ["Calcutta"],
        "Delhi": ["New Delhi"],
        "Gurugram": ["Gurgaon"],
        "Pune": ["Poona"],
        "Goa": ["Panaji", "Panjim", "Margao", "Calangute"],
        "Coorg": ["Kodagu", "Madikeri", "Mercara"],
        "Mysuru": ["Mysore"],
        "Mangaluru": ["Mangalore"],
        "Hubballi": ["Hubli"],
        "Belagavi": ["Belgaum"],
        "Shivamogga": ["Shimoga"],
        "Kalaburagi": ["Gulbarga"],
        "Ballari": ["Bellary"],
        "Vijayapura": ["Bijapur"],
        "Tumkur": ["Tumakuru"],
        "Hosapete": ["Hospet"],
        "Davangere": ["Davanagere"],
        "Thiruvananthapuram": ["Trivandrum"],
        "Kochi": ["Cochin", "Ernakulam"],
        "Kozhikode": ["Calicut"],
        "Thrissur": ["Trichur"],
        "Kollam": ["Quilon"],
        "Alleppey": ["Alappuzha"],
        "Palakkad": ["Palghat"],
        "Kannur": ["Cannanore"],
        "Pondicherry": ["Puducherry", "Pondy"],
        "Tiruchirappalli": ["Trichy", "Tiruchi"],
        "Coimbatore": ["Kovai"],
        "Ooty": ["Udhagamandalam", "Ootacamund"],
        "Thanjavur": ["Tanjore"],
        "Thoothukudi": ["Tuticorin"],
        "Mahabalipuram": ["Mamallapuram"],
        "Kanniyakumari": ["Kanyakumari", "Cape Comorin"],
        "Tirunelveli": ["Nellai"],
        "Visakhapatnam": ["Vizag"],
        "Rajamahendravaram": ["Rajahmundry"],
        "Vijayawada": ["Bezawada"],
        "Vadodara": ["Baroda"],
        "Nashik": ["Nasik"],
        "Aurangabad": ["Chhatrapati Sambhajinagar", "Sambhajinagar"],
        "Ahilyanagar": ["Ahmednagar"],
        "Sholapur": ["Solapur"],
        "Pimpri-Chinchwad": ["Chinchwad"],
        "Prayagraj": ["Allahabad"],
        "Varanasi": ["Banaras", "Benares", "Kashi"],
        "Mathura": ["Vrindavan"],
        "Shimla": ["Simla"],
        "Guwahati": ["Gauhati"],
        "Mohali": ["Sahibzada Ajit Singh Nagar", "SAS Nagar"],
        "Port Blair": ["Sri Vijaya Puram"],
        "Jamshedpur": ["Tatanagar"],
    ]
    /// As they are compared.
    static let foldedNames = oldNames.mapValues { $0.map(PlainText.folded) }
}
