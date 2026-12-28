import Auth
import DaijinCore
import Foundation
import Functions
import os
import PostgREST
import Storage

/// The places server in `backend/supabase/`, reached over HTTPS.
///
/// A thin carrier: `SupabaseRows` in the core says what every request and
/// answer looks like, and this moves them. It sends a visit's place, time, one
/// line and two photos, a handle and a name, and nothing from the ledger.
///
/// Nothing the server or the network said is kept, shown or logged. A failure
/// leaves here as one of the `SocialError`s, and the log gets that word.
actor SupabaseSocial: SocialBackend {
    /// Where the server is, and the key that tells it which app is asking.
    nonisolated struct Configuration: Hashable, Sendable {
        /// `abcdefghijklmnopqrst.supabase.co`: no scheme, no path.
        let host: String
        /// The publishable key. It is meant to ship inside an app; what a
        /// signed-in user may do is decided by the server's row rules.
        let key: String
        let url: URL

        init?(host: String?, key: String?) {
            guard
                let host = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                let key = key?.trimmingCharacters(in: .whitespacesAndNewlines),
                host.wholeMatch(of: /[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+/) != nil,
                key.utf8.count >= 16, key.utf8.allSatisfy({ (33...126).contains($0) }),
                !Self.isSecret(key),
                let url = URL(string: "https://\(host)")
            else { return nil }
            self.host = host
            self.key = key
            self.url = url
        }

        /// What the build was given through `Config/Supabase.local.xcconfig`.
        init?(bundle: Bundle = .main) {
            self.init(
                host: bundle.object(forInfoDictionaryKey: "DaijinSupabaseHost") as? String,
                key: bundle.object(forInfoDictionaryKey: "DaijinSupabaseKey") as? String
            )
        }

        /// A key that walks past every rule on the server must never be in an
        /// app. A build that was given one counts as not set up.
        private static func isSecret(_ key: String) -> Bool {
            if key.hasPrefix("sb_secret_") { return true }
            let parts = key.split(separator: ".")
            guard parts.count == 3 else { return false }
            var claims = String(parts[1]).replacing("-", with: "+").replacing("_", with: "/")
            claims += String(repeating: "=", count: (4 - claims.utf8.count % 4) % 4)
            guard let data = Data(base64Encoded: claims) else { return false }
            return String(decoding: data, as: UTF8.self).contains("service_role")
        }
    }

    /// Whether this build knows a server. Without one the app has no friends
    /// to offer and should say so, not show a sign-in that can't work.
    nonisolated static var isConfigured: Bool { Configuration(bundle: .main) != nil }

    private nonisolated static let installedKey = "social.installed"
    private nonisolated static let sessionKey = "daijin.social.session"

    private let auth: AuthClient
    private let database: PostgrestClient
    private let storage: SupabaseStorageClient
    private let functions: FunctionsClient
    private let network: URLSession
    private let log = Logger(subsystem: "Daijin", category: "Social")
    /// Links signed ahead for pictures about to be asked for, each used once.
    private var links: [String: (link: URL, until: Date)] = [:]

    /// `nil` when this build has no server.
    init?(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        guard let configuration = Configuration(bundle: bundle) else { return nil }
        self.init(configuration: configuration, defaults: defaults)
    }

    init(configuration: Configuration, defaults: UserDefaults = .standard) {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        let network = URLSession(configuration: settings)
        self.network = network

        // The key names the app and goes in its own header. It is never sent
        // as the bearer: that place is for the signed-in user's own token.
        let headers = ["apikey": configuration.key]

        // The session lives in the Keychain, which outlasts the app. An app
        // that was deleted and installed again must not still be signed in.
        let keychain = KeychainLocalStorage(service: "com.sanjaibalajee.daijin.social", accessGroup: nil)
        if !defaults.bool(forKey: Self.installedKey) {
            try? keychain.remove(key: Self.sessionKey)
            defaults.set(true, forKey: Self.installedKey)
        }

        let auth = AuthClient(
            url: configuration.url.appending(path: "auth/v1"), headers: headers, storageKey: Self.sessionKey, localStorage: keychain,
            fetch: { try await network.data(for: $0) },
            // The token is renewed when a request needs it, not on a timer.
            autoRefreshToken: false, emitLocalSessionAsInitialSession: true
        )
        self.auth = auth

        // Everything but signing in goes out as the signed-in user. Without a
        // session this throws before anything is sent.
        let signed: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            var request = request
            request.setValue("Bearer \(try await auth.session.accessToken)", forHTTPHeaderField: "Authorization")
            return try await network.data(for: request)
        }

        database = PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"), headers: headers, fetch: signed, encoder: JSONEncoder(), decoder: JSONDecoder(),
            // The outbox and the sync decide when to try again.
            retryEnabled: false
        )
        storage = SupabaseStorageClient(configuration: StorageClientConfiguration(
            url: configuration.url.appending(path: "storage/v1"), headers: headers,
            session: StorageHTTPSession(fetch: signed, upload: { request, data in
                var request = request
                request.setValue("Bearer \(try await auth.session.accessToken)", forHTTPHeaderField: "Authorization")
                return try await network.upload(for: request, from: data)
            }),
            logger: nil
        ))
        functions = FunctionsClient(url: configuration.url.appending(path: "functions/v1"), headers: headers, fetch: signed)
    }

    // MARK: - Session

    func session() async throws -> SocialSession? {
        guard let id = try? userID() else { return nil }
        do {
            return try await attempt { try await self.known(as: id) }
        } catch SocialError.signedOut {
            // The app forgets everything about friends when this says no one
            // is signed in, so only the sign-in server's own word counts.
            guard await sessionIsOver() else { return SocialSession(userID: id) }
            try? await auth.signOut(scope: .local)
            return nil
        } catch {
            // Offline: still signed in on this phone, the handle comes later.
            return SocialSession(userID: id)
        }
    }

    func signIn(with credential: AppleCredential) async throws -> SocialSession {
        // Daijin asks Apple for no email. A token that has one anyway (the
        // person once shared it with this app) would leave it on the server.
        guard !credential.identityTokenCarriesEmail else {
            log.error("Sign-in stopped: Apple's token carries an email address.")
            throw SocialError.refused
        }
        let id: SocialProfile.ID
        do {
            let session = try await auth.signInWithIdToken(
                credentials: OpenIDConnectCredentials(provider: .apple, idToken: credential.identityToken, nonce: credential.nonce)
            )
            id = Self.identifier(of: session)
        } catch {
            throw translated(error, .signIn)
        }
        if let code = credential.authorizationCode, !code.isEmpty { await keepAppleToken(code) }
        do {
            return try await attempt { try await self.known(as: id) }
        } catch {
            // Half signed in is worse than not: without knowing whether there
            // is a profile the app would offer to make one over an old one.
            try? await auth.signOut(scope: .local)
            throw error
        }
    }

    func signOut() async throws {
        links = [:]
        do {
            // Forgets the session here first, then tells the server.
            try await auth.signOut(scope: .local)
        } catch {
            let word = word(for: error)
            log.notice("Signed out on this phone; the server wasn't told: \(word, privacy: .public)")
        }
    }

    func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile {
        let row = SupabaseRows.ProfileWrite(draft, userID: try userID())
        return try await attempt {
            let table = SupabaseRows.Table.profiles
            let rows = self.database.from(table.rawValue)
            // Without the times of the two confirmations only a profile that
            // is there can change, and it keeps the ones it has.
            let data = try await self.body(
                draft.isComplete
                    ? rows.upsert(row, onConflict: table.conflictColumns).select(SupabaseRows.profileColumns)
                    : rows.update(row).eq("id", value: row.id).select(SupabaseRows.profileColumns)
            )
            guard let profile = try SupabaseRows.profiles(from: data).first else { throw SocialError.refused }
            return profile
        }
    }

    func handleStatus(_ handle: String) async throws -> HandleStatus {
        try SupabaseRows.handleStatus(from: try await call(.handleStatus, SupabaseRows.WantedHandle(handle)))
    }

    func setAvatar(_ path: String?) async throws -> SocialProfile {
        let id = try userID()
        return try await attempt {
            let data = try await self.body(
                self.database.from(SupabaseRows.Table.profiles.rawValue).update(SupabaseRows.AvatarWrite(path)).eq("id", value: id.rawValue)
                    .select(SupabaseRows.profileColumns)
            )
            guard let profile = try SupabaseRows.profiles(from: data).first else { throw SocialError.refused }
            return profile
        }
    }

    func setFindable(_ isFindable: Bool) async throws {
        let id = try userID()
        try await attempt {
            let data = try await self.body(
                self.database.from(SupabaseRows.Table.profiles.rawValue).update(SupabaseRows.FindableWrite(isFindable)).eq("id", value: id.rawValue)
                    .select(SupabaseRows.profileColumns)
            )
            guard try !SupabaseRows.profiles(from: data).isEmpty else { throw SocialError.refused }
        }
    }

    func agree(_ version: Int) async throws {
        _ = try await call(.agree, SupabaseRows.AgreeArguments(version))
    }

    func exportMe() async throws -> Data {
        _ = try userID()
        return try await attempt {
            try await self.body(self.database.rpc(SupabaseRows.Function.exportMe.rawValue))
        }
    }

    func deleteAccount() async throws -> AppleOutcome {
        _ = try userID()
        let outcome = try await attempt {
            do {
                return try await self.functions.invoke(
                    SupabaseRows.EdgeFunction.deleteAccount.rawValue, options: FunctionInvokeOptions(body: SupabaseRows.DeleteAccountBody()),
                    decode: { data, _ in SupabaseRows.appleOutcome(from: data) }
                )
            } catch FunctionsError.httpError(let code, let data) {
                throw SupabaseRows.deletionFailure(status: code, data: data)
            }
        }
        try? await auth.signOut(scope: .local)
        return outcome
    }

    // MARK: - Up

    func push(_ change: SocialChange) async throws {
        let user = try userID()
        switch change {
        case .visit(let upload) where upload.isDeleted:
            let removal = SupabaseRows.VisitRemoval(upload, userID: user, at: .now)
            try await attempt {
                _ = try await self.body(
                    self.database.from(SupabaseRows.Table.visits.rawValue).update(removal, returning: .minimal)
                        .eq("id", value: removal.id).eq("user_id", value: removal.userID)
                )
            }
        case .visit(let upload):
            _ = try await save(upload, revision: nil, again: false)
        case .reaction(let change) where change.isRemoved:
            let row = SupabaseRows.ReactionWrite(change, userID: user)
            try await attempt {
                _ = try await self.body(
                    self.database.from(SupabaseRows.Table.reactions.rawValue).delete(returning: .minimal)
                        .eq("visit_id", value: row.visitID).eq("user_id", value: row.userID).eq("kind", value: row.kind)
                )
            }
        case .reaction(let change):
            let row = SupabaseRows.ReactionWrite(change, userID: user)
            try await attempt(.paw) {
                let table = SupabaseRows.Table.reactions
                _ = try await self.body(
                    self.database.from(table.rawValue).upsert(row, onConflict: table.conflictColumns, returning: .minimal, ignoreDuplicates: true)
                )
            }
        }
    }

    func save(_ upload: VisitUpload, revision: Int?, again: Bool) async throws -> Int? {
        guard !upload.isDeleted else {
            try await push(.visit(upload))
            return nil
        }
        _ = try userID()
        return try await attempt(.visit) {
            let answer = try await self.body(
                self.database.rpc(SupabaseRows.Function.upsertPlace.rawValue, params: SupabaseRows.PlaceArguments(upload.place))
            )
            let visit = SupabaseRows.VisitWrite(upload, placeID: try SupabaseRows.placeID(from: answer), revision: revision, again: again)
            return SupabaseRows.revision(from: try await self.body(self.database.rpc(SupabaseRows.Function.saveVisit.rawValue, params: visit)))
        }
    }

    func uploadPhoto(from file: URL, to path: String) async throws {
        let user = try userID()
        // The server checks all three as well. Asking it would cost an upload.
        guard path.hasPrefix(user.rawValue + "/") else { throw SocialError.refused }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw SocialError.notFound }
        guard data.count <= SocialPaths.photoByteLimit, data.starts(with: [0xFF, 0xD8, 0xFF]) else { throw SocialError.refused }
        try await attempt {
            _ = try await self.storage.from(SupabaseRows.bucket).upload(
                path, data: data,
                // A path is used once, so what is under it never changes.
                options: FileOptions(cacheControl: "31536000", contentType: SupabaseRows.photoContentType, upsert: false)
            )
        }
    }

    func removePhotos(at paths: [String]) async throws {
        let user = try userID()
        let own = paths.filter { $0.hasPrefix(user.rawValue + "/") }
        guard !own.isEmpty else { return }
        try await attempt {
            _ = try await self.storage.from(SupabaseRows.bucket).remove(paths: own)
        }
    }

    func registerPushToken(_ registration: PushRegistration) async throws {
        let row = SupabaseRows.PushTokenWrite(registration, userID: try userID())
        try await attempt {
            let table = SupabaseRows.Table.pushTokens
            _ = try await self.body(self.database.from(table.rawValue).upsert(row, onConflict: table.conflictColumns, returning: .minimal))
        }
    }

    func removePushToken(deviceID: String) async throws {
        let user = try userID()
        try await attempt {
            _ = try await self.body(
                self.database.from(SupabaseRows.Table.pushTokens.rawValue).delete(returning: .minimal)
                    .eq("user_id", value: user.rawValue).eq("device_id", value: deviceID)
            )
        }
    }

    func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?) async throws {
        let row = SupabaseRows.NoticeWrite(choices, silent: silent, userID: try userID())
        try await attempt {
            let table = SupabaseRows.Table.noticeChoices
            _ = try await self.body(self.database.from(table.rawValue).upsert(row, onConflict: table.conflictColumns, returning: .minimal))
        }
    }

    // MARK: - Down

    func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
        _ = try userID()
        return try await attempt {
            let arguments = SupabaseRows.ChangesArguments(after: cursor, limit: limit)
            return try SupabaseRows.changes(from: try await self.body(self.database.rpc(SupabaseRows.Function.changesSince.rawValue, params: arguments)))
        }
    }

    func fetchPhoto(at path: String, to file: URL) async throws {
        _ = try userID()
        try await attempt {
            // A link that works for a minute, for this one file. It holds a
            // token, so it stays in this actor.
            let link = if let ready = self.takeLink(to: path) { ready } else {
                try await self.storage.from(SupabaseRows.bucket).createSignedURL(path: path, expiresIn: Self.linkSeconds)
            }
            let (arrived, response) = try await self.network.download(from: link)
            defer { try? FileManager.default.removeItem(at: arrived) }
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SocialError.offline }
            guard status == 200 else { throw SupabaseFailure.status(status) }
            let size = try arrived.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= SocialPaths.photoByteLimit else { throw SocialError.notFound }

            let files = FileManager.default
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // One that is there already has the same picture and may be on screen.
            guard !files.fileExists(atPath: file.path(percentEncoded: false)) else { return }
            do { try files.moveItem(at: arrived, to: file) } catch CocoaError.fileWriteFileExists {}
        }
    }

    /// Asks for all of these links at once. Whatever comes of it, `fetchPhoto`
    /// signs the ones that are missing by itself.
    func preparePhotos(at paths: [String]) async {
        let now = Date.now
        links = links.filter { $0.value.until > now }
        let missing = paths.filter { links[$0] == nil }
        guard missing.count > 1, (try? userID()) != nil else { return }
        guard let signed = try? await storage.from(SupabaseRows.bucket).createSignedURLs(paths: missing, expiresIn: Self.linkSeconds) else { return }
        // Ten seconds less than they last, so none ends on its way.
        for case .success(let path, let link) in signed { links[path] = (link, now + Double(Self.linkSeconds) - 10) }
    }

    private static let linkSeconds = 60

    private func takeLink(to path: String) -> URL? {
        guard let ready = links.removeValue(forKey: path), ready.until > .now else { return nil }
        return ready.link
    }

    // MARK: - People

    func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
        var prefix = handlePrefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if prefix.hasPrefix("@") { prefix.removeFirst() }
        guard prefix.count >= 3 else { return [] }
        _ = try userID()
        return try await attempt {
            try SupabaseRows.profiles(
                from: try await self.body(self.database.rpc(SupabaseRows.Function.findProfiles.rawValue, params: SupabaseRows.HandlePrefix(prefix)))
            )
        }
    }

    func invitedProfile(handle: String) async throws -> SocialProfile? {
        try SupabaseRows.profiles(from: try await call(.invitedProfile, SupabaseRows.InvitedHandle(handle))).first
    }

    func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status {
        try SupabaseRows.friendStatus(from: try await call(.requestFriend, SupabaseRows.Target(id)))
    }

    func acceptFriend(_ id: SocialProfile.ID) async throws {
        _ = try await call(.acceptFriend, SupabaseRows.Other(id))
    }

    @discardableResult
    func removeFriend(_ id: SocialProfile.ID) async throws -> Bool {
        try SupabaseRows.removed(from: try await call(.removeFriend, SupabaseRows.Other(id)))
    }

    func block(_ id: SocialProfile.ID) async throws {
        _ = try await call(.blockUser, SupabaseRows.Target(id))
    }

    func unblock(_ id: SocialProfile.ID) async throws {
        _ = try await call(.unblockUser, SupabaseRows.Target(id))
    }

    func blockedProfiles() async throws -> [BlockedProfile] {
        _ = try userID()
        return try await attempt {
            try SupabaseRows.blocked(from: try await self.body(self.database.rpc(SupabaseRows.Function.blockedProfiles.rawValue)))
        }
    }

    func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool) async throws {
        _ = try await call(.setCloseFriend, SupabaseRows.CloseArguments(id, isClose))
    }

    func report(_ report: SocialReport) async throws {
        _ = try await call(.report, SupabaseRows.ReportArguments(report))
    }

    // MARK: - Together

    func together() async throws -> Together {
        _ = try userID()
        return try await attempt {
            try SupabaseRows.together(from: try await self.body(self.database.rpc(SupabaseRows.Function.together.rawValue)))
        }
    }

    func send(_ change: TogetherChange) async throws {
        switch change {
        case .savePlan(let draft):
            let places = try await placeIDs(of: draft.options.map(\.spot))
            _ = try await call(.savePlan, SupabaseRows.PlanArguments(draft, placeIDs: places))
        case .answerPlan(let id, let answer, let votes): _ = try await call(.answerPlan, SupabaseRows.AnswerArguments(id, answer, votes: votes))
        case .settlePlan(let id, let option): _ = try await call(.settlePlan, SupabaseRows.SettleArguments(id, option))
        case .cancelPlan(let id): _ = try await call(.cancelPlan, SupabaseRows.PlanArgument(id))
        case .leavePlan(let id): _ = try await call(.leavePlan, SupabaseRows.PlanArgument(id))
        case .leaveNote(let draft):
            guard let place = try await placeIDs(of: [draft.spot]).first else { throw SocialError.refused }
            _ = try await call(.leaveNote, SupabaseRows.NoteArguments(draft, placeID: place))
        case .openNote(let id): _ = try await openNote(id)
        case .thankNote(let id): _ = try await call(.thankNote, SupabaseRows.NoteArgument(id))
        case .removeNote(let id): _ = try await call(.removeNote, SupabaseRows.NoteArgument(id))
        case .sendReply(let draft): _ = try await call(.sendReply, SupabaseRows.ReplyArguments(draft))
        case .removeReply(let id): _ = try await call(.removeReply, SupabaseRows.ReplyArgument(id))
        case .sayInPlan(let draft): _ = try await call(.sayInPlan, SupabaseRows.PlanLineArguments(draft))
        case .removePlanLine(let id): _ = try await call(.removePlanLine, SupabaseRows.PlanLineArgument(id))
        case .setFavourites(let spots):
            let places = try await placeIDs(of: spots)
            _ = try await call(.setFavourites, SupabaseRows.FavouritesArguments(spots, placeIDs: places))
        }
    }

    func openNote(_ id: LeftNote.ID) async throws -> String {
        let answer = try await call(.openNote, SupabaseRows.NoteArgument(id))
        return try await attempt { try SupabaseRows.noteText(from: answer) }
    }

    /// Each place through `upsert_place`, as for a visit, so a friend's place
    /// becomes one this user may name.
    private func placeIDs(of spots: [TogetherPlace]) async throws -> [SharedPlace.ID] {
        var ids: [SharedPlace.ID] = []
        for spot in spots {
            let answer = try await call(.upsertPlace, SupabaseRows.PlaceArguments(spot.place.reference))
            ids.append(try await attempt { try SupabaseRows.placeID(from: answer) })
        }
        return ids
    }

    // MARK: - Carrying

    /// Calls a function and hands back its answer unread. An answer that
    /// can't be read afterwards counts as the call not having got through.
    private func call(_ function: SupabaseRows.Function, _ arguments: some Encodable & Sendable) async throws -> Data {
        _ = try userID()
        return try await attempt {
            try await self.body(self.database.rpc(function.rawValue, params: arguments))
        }
    }

    private func body(_ request: PostgrestBuilder) async throws -> Data {
        let response: PostgrestResponse<Void> = try await request.execute()
        return response.data
    }

    /// The user as their own profile row has them, if they have made one.
    private func known(as id: SocialProfile.ID) async throws -> SocialSession {
        let rows = try await body(
            database.from(SupabaseRows.Table.profiles.rawValue).select(SupabaseRows.ownProfileColumns).eq("id", value: id.rawValue)
        )
        return try SupabaseRows.session(from: rows, userID: id)
    }

    /// Hands Apple's one-time code to the server, which keeps what it buys so
    /// that deleting the account can also end it at Apple. Signing in doesn't
    /// wait on it: without it the account is still deleted here in full.
    private func keepAppleToken(_ code: String) async {
        do {
            try await functions.invoke(
                SupabaseRows.EdgeFunction.appleToken.rawValue,
                options: FunctionInvokeOptions(body: SupabaseRows.AppleTokenBody(authorizationCode: code))
            )
        } catch {
            let word = word(for: error)
            log.error("Apple's code wasn't kept for deleting the account later: \(word, privacy: .public)")
        }
    }

    /// Whether the sign-in server itself says this session has ended.
    private func sessionIsOver() async -> Bool {
        do {
            try await auth.refreshSession()
            return false
        } catch {
            return translated(error, .plain) == .signedOut
        }
    }

    private func userID() throws -> SocialProfile.ID {
        guard let session = auth.currentSession else { throw SocialError.signedOut }
        return Self.identifier(of: session)
    }

    private nonisolated static func identifier(of session: Session) -> SocialProfile.ID {
        SocialProfile.ID(session.user.id.uuidString.lowercased())
    }

    // MARK: - What went wrong

    private enum Attempt {
        case plain
        case signIn
        /// Giving a paw, where "not allowed" can only mean the visit is gone.
        case paw
        /// Sending a visit, where a day's limit is worth waiting out.
        case visit
    }

    private func attempt<Value>(_ kind: Attempt = .plain, _ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch {
            throw translated(error, kind)
        }
    }

    /// Reduces any failure to what can be done about it. Codes, status numbers
    /// and the server's own word for a limit are read, and go no further.
    private func translated(_ error: any Error, _ kind: Attempt) -> SocialError {
        switch error {
        case let error as SocialError:
            return error
        case let error as PostgrestError:
            return switch kind {
            case .paw: SupabaseFailure.paw(code: error.code)
            case .visit: SupabaseFailure.visit(code: error.code, message: error.message)
            case .plain, .signIn: SupabaseFailure.database(code: error.code, message: error.message)
            }
        case let error as StorageError:
            return SupabaseFailure.storage(status: error.statusCode, word: error.error)
        case let error as FunctionsError:
            if case .httpError(let code, _) = error { return SupabaseFailure.status(code) }
            return .offline
        case let error as HTTPError:
            return SupabaseFailure.status(error.response.statusCode)
        case let error as AuthError:
            switch error {
            case .api(_, let code, _, let response):
                return SupabaseFailure.auth(code: code.rawValue, status: response.statusCode, signingIn: kind == .signIn)
            case .sessionMissing, .refreshDiscarded:
                return kind == .signIn ? .refused : .signedOut
            default:
                return kind == .signIn ? .refused : .offline
            }
        case is URLError, is CancellationError:
            return .offline
        default:
            let domain = (error as NSError).domain, code = (error as NSError).code
            log.error("Unexpected failure: \(domain, privacy: .public) \(code, privacy: .public)")
            return .offline
        }
    }

    /// The one word a failure comes down to, for the log.
    private func word(for error: any Error) -> String {
        String(describing: translated(error, .plain))
    }
}
