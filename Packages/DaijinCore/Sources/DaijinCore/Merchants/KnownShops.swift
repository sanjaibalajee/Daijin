import Foundation

/// Shops many people in India pay, and what they sell. A name in here gets its
/// category without a question, and a rule the user confirmed still wins.
///
/// Add a shop under its everyday name. `also` holds other names banks print for
/// the same shop. Spaces, capitals, "Pvt Ltd" and names a bank cut short need no
/// line of their own. Leave out anything that is also a person's name, or a
/// company with shops of different kinds, and add a new `refreshMerchants`
/// migration in `LedgerSchema` so payments already stored gain from it.
enum KnownShops {
    struct Shop: Sendable {
        /// What rules and entries remember it by.
        let key: String
        let categoryID: SpendingCategory.ID
    }

    /// The shop whose name `words` starts with.
    static func shop(for words: [String]) -> Shop? {
        let whole = words.joined()
        if let shop = shops[whole] ?? companies[whole] { return shop }
        if whole.count >= shortestCut,
           let cut = names.first(where: { $0.whole.hasPrefix(whole) && whole.count > $0.firstWord }) {
            return shops[cut.whole]
        }
        // The longest name wins, so "Swiggy Instamart" is not read as "Swiggy".
        for count in (1..<max(words.count, 1)).reversed() {
            if let shop = shops[words.prefix(count).joined()] { return shop }
        }
        return nil
    }

    /// A category every kind of shop with this word in its name shares. Two words
    /// that disagree, as in "Airport Cafe", say nothing.
    static func category(fromWordsIn words: [String]) -> SpendingCategory.ID? {
        let found = Set(words.compactMap { tellingWords[$0] })
        return found.count == 1 ? found.first : nil
    }

    static func suggestion(for words: [String]) -> SpendingCategory.ID? {
        words.lazy.compactMap { tellingWords[$0] ?? hints[$0] }.first
    }

    /// Shops that may be charged under their owner's name.
    static func isOwner(_ key: String, of other: String) -> Bool {
        owners[key]?.contains(other) == true
    }

    // MARK: - Names

    /// Axis prints 11 characters of a name. Fewer than this could be any shop.
    private static let shortestCut = 9

    private static let owners: [String: Set<String>] = [
        "eternal": ["zomato", "blinkit", "district dining", "district movies"],
    ]

    private static let known: [(category: SpendingCategory.ID, shops: [(name: String, also: [String])])] = [
        (SpendingCategory.foodDelivery, [
            ("swiggy", ["bundl technologies"]),
            ("zomato", []),
            ("eatclub", ["box8"]),
            ("eatsure", ["faasos", "rebel foods"]),
            ("magicpin", []),
            ("toing", []),
        ]),
        (SpendingCategory.cafes, [
            ("district dining", []),
            ("swiggy dineout", ["dineout"]),
            ("eazydiner", []),
            ("starbucks", ["tata starbucks"]),
            ("third wave coffee", []),
            ("blue tokai", []),
            ("cafe coffee day", ["coffee day"]),
            ("chai point", []),
            ("chai kings", []),
            ("chaayos", []),
            ("tim hortons", []),
            ("barista coffee", []),
            ("mcdonalds", ["hardcastle restaurants", "connaught plaza restaurants"]),
            ("burger king", []),
            ("kfc", []),
            ("dominos", ["jubilant foodworks"]),
            ("pizza hut", []),
            ("pizza 4ps", []),
            ("the pizza bakery", []),
            ("taco bell", []),
            ("california burrito", []),
            ("popeyes", []),
            ("subway", []),
            ("wow momo", []),
            ("barbeque nation", []),
            ("haldirams", []),
            ("bikanervala", []),
            ("adyar ananda bhavan", ["a2b"]),
            ("saravana bhavan", ["hotel saravana bhavan"]),
            ("sangeetha veg", []),
            ("vasanta bhavan", ["namma veedu vasanta bhavan"]),
            ("murugan idli", []),
            ("ajs food chains", []),
            ("chin lung", []),
            ("boba bhai", []),
            ("baskin robbins", []),
            ("haagen dazs", []),
            ("ibaco", []),
            ("milano ice cream", []),
            ("cream stone", []),
            ("cookie man", []),
            ("krispy kreme", []),
            ("theobroma", []),
            ("mcrennett", []),
            ("compass india food", []),
            ("tajsats", []),
            ("daalchini", []),
        ]),
        (SpendingCategory.groceries, [
            ("swiggy instamart", ["instamart"]),
            ("zepto", ["kiranakart", "geddit convenience"]),
            ("blinkit", ["blink commerce", "grofers"]),
            ("bigbasket", ["bbnow", "bbdaily", "innovative retail concepts", "supermarket grocery supplies"]),
            ("dmart", ["avenue supermarts", "avenue e commerce"]),
            ("jiomart", []),
            ("flipkart minutes", []),
            ("amazon fresh", ["amazon now"]),
            ("reliance fresh", ["reliance smart"]),
            ("more supermarket", ["more retail"]),
            ("spencers retail", []),
            ("natures basket", []),
            ("nilgiris", []),
            ("ratnadeep", []),
            ("kovai pazhamudir", ["kpn farm fresh"]),
            ("licious", ["delightful gourmet"]),
            ("freshtohome", []),
            ("country delight", []),
            ("milkbasket", []),
            ("7 eleven", ["seven eleven"]),
        ]),
        (SpendingCategory.transport, [
            ("uber", []),
            ("ola cabs", ["ani technologies"]),
            ("rapido", ["roppen transportation"]),
            ("namma yatri", []),
            ("namma metro", ["bangalore metro", "bmrcl"]),
            ("delhi metro", ["dmrc"]),
            ("chennai metro", ["cmrl"]),
            ("hyderabad metro", []),
            ("mumbai metro", []),
            ("kochi metro", []),
            ("yulu", []),
            ("bounce infinity", []),
            ("ather energy", []),
            ("fastag", []),
            ("park plus", []),
            ("indian oil", ["iocl"]),
            ("hindustan petroleum", ["hpcl"]),
            ("bharat petroleum", ["bpcl"]),
            ("shell india", ["shell petrol"]),
            ("nayara energy", []),
        ]),
        (SpendingCategory.shopping, [
            ("amazon", ["asspl", "amazon seller services"]),
            ("flipkart", []),
            ("myntra", []),
            ("ajio", []),
            ("meesho", ["fashnear technologies"]),
            ("nykaa", []),
            ("tata cliq", []),
            ("snapdeal", []),
            ("firstcry", []),
            ("snitch apparels", ["snitch"]),
            ("bewakoof", []),
            ("the souled store", []),
            ("decathlon", []),
            ("mokobara", []),
            ("westside", []),
            ("zudio", []),
            ("max fashion", []),
            ("lifestyle international", ["lifestyle stores"]),
            ("shoppers stop", []),
            ("pantaloons", []),
            ("reliance trends", []),
            ("uniqlo", []),
            ("zara india", ["inditex trent"]),
            ("levis", []),
            ("nike india", []),
            ("adidas", []),
            ("puma sports", []),
            ("skechers", []),
            ("crocs", []),
            ("bata india", []),
            ("croma", ["infiniti retail"]),
            ("reliance digital", []),
            ("vijay sales", []),
            ("poorvika", []),
            ("oneplus", []),
            ("boat lifestyle", ["imagine marketing"]),
            ("home centre", ["home center"]),
            ("ikea", []),
            ("pepperfry", []),
            ("miniso", []),
            ("tanishq", []),
            ("malabar gold", []),
            ("kalyan jewellers", []),
            ("joyalukkas", []),
            ("titan company", []),
        ]),
        (SpendingCategory.entertainment, [
            ("bookmyshow", ["bigtree entertainment"]),
            ("district movies", ["district events"]),
            ("pvr inox", ["pvr", "inox leisure"]),
            ("cinepolis", []),
            ("ags cinemas", ["ags entertainment"]),
            ("vgp wonder world", ["vgp universal kingdom"]),
            ("wonderla", []),
            ("smaaash", []),
            ("timezone", []),
            ("netflix", []),
            ("spotify", []),
            ("amazon prime", []),
            ("hotstar", ["jiohotstar", "disney hotstar"]),
            ("sony liv", ["sonyliv"]),
            ("youtube", ["google youtube"]),
            ("steam games", ["steampowered", "valve steam"]),
            ("playstation", []),
        ]),
        (SpendingCategory.bills, [
            ("airtel", ["bharti airtel"]),
            ("jio", ["reliance jio"]),
            ("vodafone idea", ["vi prepaid", "vi postpaid"]),
            ("bsnl", []),
            ("matrix cellular", []),
            ("act fibernet", ["atria convergence"]),
            ("hathway", []),
            ("tata play", ["tata sky"]),
            ("bescom", []),
            ("tangedco", ["tneb"]),
            ("tata power", []),
            ("adani electricity", []),
            ("mahadiscom", ["msedcl"]),
            ("indane", []),
            ("mahanagar gas", []),
            ("indraprastha gas", []),
            ("apple services", ["apple com bill"]),
            ("google one", []),
            ("google cloud", []),
            ("google workspace", []),
            ("openai", ["chatgpt"]),
            ("anthropic", ["claude ai"]),
            ("microsoft", []),
            ("adobe", []),
            ("notion labs", []),
            ("github", []),
            ("hostinger", []),
            ("godaddy", []),
            ("namecheap", []),
        ]),
        (SpendingCategory.home, [
            ("urban company", ["urbanclap", "urbancompany"]),
            ("nobroker", []),
            ("mygate", []),
            ("furlenco", []),
            ("rentomojo", []),
        ]),
        (SpendingCategory.health, [
            ("apollo pharmacy", ["apollo 24 7"]),
            ("apollo hospitals", []),
            ("pharmeasy", []),
            ("netmeds", []),
            ("tata 1mg", ["1mg"]),
            ("medplus", []),
            ("practo", []),
            ("fortis", []),
            ("manipal hospitals", []),
            ("dr lal pathlabs", []),
            ("thyrocare", []),
            ("lenskart", []),
            ("cult fit", ["curefit", "cultfit"]),
        ]),
        (SpendingCategory.travel, [
            ("irctc", ["indian railway"]),
            ("indigo airlines", ["interglobe aviation"]),
            ("air india", []),
            ("akasa air", ["snv aviation"]),
            ("spicejet", []),
            ("makemytrip", []),
            ("goibibo", []),
            ("cleartrip", []),
            ("ixigo", ["le travenues"]),
            ("easemytrip", []),
            ("yatra online", []),
            ("redbus", []),
            ("abhibus", []),
            ("ksrtc", []),
            ("airbnb", []),
            ("booking com", []),
            ("agoda", []),
            ("oyo", ["oravel stays"]),
            ("radisson", []),
            ("marriott", []),
        ]),
    ]

    /// Every spelling without its spaces: "BOOK MY SHOW" is "bookmyshow".
    private static let shops: [String: Shop] = Dictionary(
        known.flatMap { group in
            group.shops.flatMap { shop in
                ([shop.name] + shop.also).map { ($0.filter { $0 != " " }, Shop(key: shop.name, categoryID: group.category)) }
            }
        },
        uniquingKeysWith: { first, _ in first }
    )

    /// Names a bank may cut short, sorted so a cut gives the same shop every
    /// time. The first word alone is not a cut: "Hyderabad" is not its metro.
    private static let names: [(whole: String, firstWord: Int)] = known
        .flatMap { $0.shops.flatMap { [$0.name] + $0.also } }
        .map { name in (name.filter { $0 != " " }, name.prefix { $0 != " " }.count) }
        .sorted { $0.0 < $1.0 }

    /// Names that count only when nothing follows them.
    private static let companies: [String: Shop] = [
        // Zomato's company. Its other shops usually print their own names.
        "eternal": Shop(key: "eternal", categoryID: SpendingCategory.foodDelivery),
        // "CALIFORNIA BURRITO", cut at its space.
        "california": Shop(key: "california burrito", categoryID: SpendingCategory.cafes),
    ]

    // MARK: - Words

    /// Certain enough to use without asking.
    private static let tellingWords: [String: SpendingCategory.ID] = words([
        SpendingCategory.cafes: [
            "cafe", "coffee", "restaurant", "restaurants", "restobar", "bakery", "bakers", "cakes", "pizza", "pizzeria", "burger", "burgers",
            "biryani", "biriyani", "shawarma", "idli", "dosa", "darshini", "sweets",
        ],
        SpendingCategory.groceries: ["supermarket", "supermarkets", "hypermarket", "kirana"],
        SpendingCategory.transport: ["petrol", "petroleum", "fuels", "parking"],
        SpendingCategory.shopping: ["jewellers", "jewellery", "textiles", "footwear"],
        SpendingCategory.entertainment: ["cinema", "cinemas", "theatre", "theatres", "multiplex"],
        SpendingCategory.bills: ["electricity", "broadband", "hosting"],
        SpendingCategory.health: [
            "pharmacy", "chemist", "chemists", "medicals", "hospital", "hospitals", "clinic", "dental", "diagnostics",
        ],
        SpendingCategory.travel: ["airport", "airlines", "airways"],
    ])

    /// Only ever offered.
    private static let hints: [String: SpendingCategory.ID] = words([
        SpendingCategory.cafes: ["chai", "tea", "foods", "food", "bhavan", "kitchen", "resto", "bar", "pub", "icecream", "dessert"],
        SpendingCategory.groceries: ["stores", "vegetables", "dairy", "fruits", "mart"],
        SpendingCategory.transport: ["auto", "metro", "taxi", "cabs"],
        SpendingCategory.shopping: ["fashion", "apparels", "tailor", "tailors", "electronics"],
        SpendingCategory.home: ["rent"],
        SpendingCategory.health: ["medico", "gym", "salon"],
        SpendingCategory.travel: ["hotel", "hotels", "resort", "travels"],
    ])

    private static func words(_ groups: [SpendingCategory.ID: [String]]) -> [String: SpendingCategory.ID] {
        Dictionary(groups.flatMap { category, words in words.map { ($0, category) } }, uniquingKeysWith: { first, _ in first })
    }
}
