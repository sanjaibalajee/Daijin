import Foundation
@testable import DaijinCore

/// Words that would mean money, a bank or a ledger row had found its way into
/// something that leaves the phone.
enum WireWords {
    static let all = ["amount", "minor", "money", "rupee", "paise", "card", "account", "merchant", "email", "entry"]

    static func found(in names: some Sequence<String>) -> [String] {
        names.filter { name in all.contains { name.lowercased().contains($0) } }.sorted()
    }
}

/// Hands out a small made-up file for every photo it is asked for, the way the
/// app hands over resized JPEGs.
final class PhotoShelf: SocialPhotoProviding, Sendable {
    let directory: URL

    init() {
        directory = FileManager.default.temporaryDirectory.appending(path: "daijin-social-tests-\(UUID().uuidString)")
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func uploads(forPhoto fileName: String, thumb thumbName: String) async throws -> SocialPhotoFiles {
        // A photo named like this was swept before it could be sent.
        if fileName.hasPrefix("missing") { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = SocialPhotoFiles(photo: directory.appending(path: fileName + ".jpg"), thumb: directory.appending(path: thumbName + ".jpg"))
        try Data("photo of \(fileName)".utf8).write(to: files.photo)
        try Data("thumb of \(thumbName)".utf8).write(to: files.thumb)
        return files
    }
}

/// One pretend iPhone: its own journal, its own social file and its own
/// session on a shared pretend server.
struct Handset: Sendable {
    let server: ScriptedSocial
    let backend: ScriptedSocial.Phone
    let journal: JournalStore
    let store: SocialStore
    let sync: SocialSync
    let shelf: PhotoShelf
    let me: SocialProfile.ID

    /// A phone that is switched on and nothing more.
    static func make(_ name: String, as person: String? = nil, on server: ScriptedSocial, pageSize: Int = 200) async throws -> Handset {
        let backend = server.phone(name)
        let journal = try await JournalStore.fixture()
        let store = try SocialStore.inMemory(now: Fixture.now)
        let shelf = PhotoShelf()
        return Handset(
            server: server, backend: backend, journal: journal, store: store,
            sync: SocialSync(store: store, backend: backend, photos: shelf, pageSize: pageSize), shelf: shelf,
            me: ScriptedSocial.userID(for: AppleCredential.scripted(person ?? name).identityToken)
        )
    }

    /// A phone whose owner signed in and made a profile under `name`.
    static func joined(
        _ name: String, as person: String? = nil, handle: String? = nil, on server: ScriptedSocial, sharingEarlierVisits: Bool = true,
        pageSize: Int = 200, now: Date = Fixture.now
    ) async throws -> Handset {
        let phone = try await make(name, as: person, on: server, pageSize: pageSize)
        try await phone.sync.signIn(with: .scripted(person ?? name), sharingEarlierVisits: sharingEarlierVisits, now: now)
        // Someone who signs in on a second phone has their profile already.
        if try await phone.store.session()?.hasProfile != true {
            try await phone.sync.saveProfile(
                ProfileDraft(handle: handle ?? "\(person ?? name)_test", displayName: (person ?? name).capitalized, adultConfirmedAt: now, consentAt: now)
            )
        }
        return phone
    }

    /// A visit with a kept photo, as the capture screen leaves it.
    @discardableResult
    func visit(
        _ id: Visit.ID = .make(), at place: Place? = Spots.kiosk, on date: Date = Fixture.date(16, 13), note: String = "Filter coffee",
        photo: String? = "p1", audience: Visit.Audience? = nil
    ) async throws -> Visit {
        try await journal.addVisit(
            id: id, at: place?.id, startedAt: date, note: note, origin: .photo, audience: audience,
            moment: photo.map { Spots.photo($0, at: date) }, now: date
        )
    }

    /// Looks at the whole journal, then sends.
    @discardableResult
    func share(now: Date = Fixture.now, force: Bool = false) async throws -> SocialSync.PushOutcome {
        try await sync.noteAll(in: journal, now: now)
        return try await sync.push(now: now, force: force)
    }

    func feedNotes() async throws -> [String] {
        try await store.feed(calendar: Fixture.calendar).flatMap(\.items).map { $0.visit.note ?? "" }
    }
}

extension ScriptedSocial {
    /// Two people who asked and accepted.
    func befriend(_ one: Handset, _ other: Handset, now: Date = Fixture.now) async throws {
        try await one.sync.requestFriend(other.me, now: now)
        try await other.sync.acceptFriend(one.me, now: now)
        try await one.sync.pull(now: now)
    }
}
