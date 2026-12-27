import Foundation

// The words the server refuses as a word of their own, and how it reads a text
// before it looks for them: `private.plain_text` and `private.has_whole_word`.

extension ScriptedSocial {
    /// Refused in every text when it stands there as a word of its own.
    static let wholeWords: Set<String> = [
        // English
        "fuck", "fucks", "fucked", "fucker", "fuckers", "fuckin", "fucking", "fuckoff", "fuckyou", "fuckface", "motherfucker",
        "motherfuckers", "motherfucking", "sisterfucker", "cunt", "cunts", "whore", "whores", "slut", "sluts", "slutty", "bitch",
        "bitches", "bastard", "bastards", "asshole", "assholes", "arsehole", "arseholes", "dickhead", "dickheads", "cocksucker",
        "cocksuckers", "wanker", "wankers", "twat", "twats", "faggot", "faggots", "nigger", "niggers", "nigga", "niggas", "chink",
        "chinks", "chinky", "chinki", "gook", "gooks", "tranny", "trannies", "retard", "retards", "retarded", "wetback", "wetbacks",
        "raghead", "ragheads", "rapist", "rapists", "pedophile", "pedophiles", "paedophile", "paedophiles",
        // Hindi
        "chutiya", "chutiye", "chutiyo", "chutiyapa", "chootiya", "chootiye", "bhenchod", "behenchod", "bahenchod", "banchod", "benchod",
        "madarchod", "maderchod", "madharchod", "bhosdike", "bhosadike", "bhosdiwale", "bhosdi", "bhosda", "bhosdika", "gandu", "gaandu",
        "gaand", "lavda", "lavde", "lawda", "lodu", "randi", "randikhana", "haramzada", "haramzade", "haramzaadi", "haramkhor", "harami",
        "chodu", "jhaatu", "jhatu", "jhaant", "bsdk", "bhadwa", "bhadwe", "bhadva", "bhadve",
        // Tamil
        "punda", "pundai", "pundamavane", "pundamavan", "thevdiya", "thevidiya", "thevudiya", "thevdiyapaiya", "thevidiyapaiya",
        "thevidiyapaiyan", "ommala", "ngommala", "ngotha", "koothi", "mayiru", "poolu",
        // Kannada
        "sulemaga", "soolemaga", "sulemagane", "bolimaga", "bolimagane", "bosudi",
        // Telugu
        "lanja", "lanjakodaka", "lanjakoduku", "lanjakodukulu", "modda", "pooku", "erripuka", "yerripuka", "mundamopi",
        // Malayalam
        "poorimone", "poorimole", "thayoli", "mayire", "pulayadi", "pulayadimone", "koothichi",
    ]

    /// Letters of other alphabets and the Latin ones they look like, in the same order.
    static let lookAlikes = "авекмнорстухіјѕһԁԛԝѵӏүпьАВЕКМНОРСТУХІЈЅҺԀԚԜѴӀҮαβγεηικμνορτυχωΑΒΕΖΗΙΚΜΝΟΡΤΥΧøØłŁđĐħĦıɑəɡɪʟɴʀʙʜʏꜰꜱᴀᴄᴅᴇᴊᴋᴍᴏᴘᴛᴜᴠᴡᴢß"
    static let lookedLike = "abekmhopctyxijshdqwvlynbabekmhopctyxijshdqwviyabyenikuvoptuxwabezhikmnoptyxoollddhhiaegilnrbhyfsacdejkmoptuvwzs"

    private static let plainLetters = Dictionary(
        zip(lookAlikes.unicodeScalars, lookedLike.unicodeScalars), uniquingKeysWith: { first, _ in first }
    )

    /// Marks nobody sees, or that only stand on a letter.
    private static let unseen: [ClosedRange<UInt32>] = [
        0xAD...0xAD, 0x300...0x36F, 0x61C...0x61C, 0x180E...0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0xFE00...0xFE0F,
        0xFEFF...0xFEFF,
    ]

    /// What a person reads, in plain small letters: styled and accented
    /// letters as the letter itself, marks that can't be seen dropped, and
    /// letters that look like a Latin one as that one.
    static func plain(_ text: String) -> String {
        var plain = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars where !unseen.contains(where: { $0.contains(scalar.value) }) {
            plain.append(plainLetters[scalar] ?? scalar)
        }
        return String(plain).lowercased()
    }

    /// Whether one of the words of `plain` is on the list, with digits and
    /// signs read as letters, and without those that only stand before or
    /// after it. A letter may be there more often than the list has it, never
    /// less often.
    static func hasWholeWord(_ plain: String) -> Bool {
        func isLetter(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar) }
        func isSign(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) || scalar == "@" || scalar == "$" || scalar == "!" }
        return plain.unicodeScalars.split { !isLetter($0) && !isSign($0) }.contains { part in
            guard part.contains(where: isLetter), let first = part.firstIndex(where: isLetter), let last = part.lastIndex(where: isLetter) else { return false }
            var end = part.endIndex
            while end > part.startIndex, part[part.index(before: end)] == "!" { end = part.index(before: end) }
            return [part[..<end], part[first...last]].contains { variant in
                // A digit that stands for no letter makes it another word.
                guard !variant.contains(where: { $0 == "2" || $0 == "6" || $0 == "9" }) else { return false }
                return [Character("i"), Character("l")].contains { one in
                    let runs = runs(fold(String(variant), one: one))
                    return wholeRuns[runs.map(\.letter)]?.contains { word in zip(runs, word).allSatisfy { $0.count >= $1.count } } == true
                }
            }
        }
    }

    private struct Run {
        var letter: Character
        var count: Int
    }

    private static func runs(_ word: String) -> [Run] {
        word.reduce(into: []) { runs, letter in
            if runs.last?.letter == letter { runs[runs.count - 1].count += 1 } else { runs.append(Run(letter: letter, count: 1)) }
        }
    }

    /// The list by its words' letters, each once where it stands several times in a row.
    private static let wholeRuns = Dictionary(grouping: wholeWords.map(runs)) { $0.map(\.letter) }
}
