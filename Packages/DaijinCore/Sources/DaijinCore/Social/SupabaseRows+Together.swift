import Foundation

// Plans, left notes, replies and favourites: the arguments of their functions
// and the answer of `together()`.

// MARK: - What the phone sends

extension SupabaseRows {
    /// A place inside a plan or the favourites, once `upsert_place` has given
    /// its identifier. The label and the spot are the user's own, and only
    /// sent for an Apple place, as with a visit.
    public struct SpotArgument: Encodable, Hashable, Sendable {
        /// The option's own identifier. Favourites have none.
        public var id: String?
        public var placeID: String
        public var placeLabel: String?
        public var latitude: Double?
        public var longitude: Double?

        public init(_ spot: TogetherPlace, id: SharedPlan.Option.ID? = nil, placeID: SharedPlace.ID) {
            self.id = id?.rawValue.lowercased()
            self.placeID = placeID.rawValue.lowercased()
            guard spot.applePlaceID != nil else { return }
            placeLabel = SupabaseRows.placeName(spot.placeLabel, to: VisitUpload.labelLimit)
            if let latitude = spot.latitude, let longitude = spot.longitude, (-90...90).contains(latitude), (-180...180).contains(longitude) {
                self.latitude = latitude
                self.longitude = longitude
            }
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case placeID = "place_id"
            case placeLabel = "place_label"
            case latitude = "lat"
            case longitude = "lng"
        }
    }

    /// The arguments of `save_plan`.
    public struct PlanArguments: Encodable, Hashable, Sendable {
        public var plan: String
        public var startsAt: String
        public var options: [SpotArgument]
        public var people: [String]
        /// Those of them who are asked again if they had left the plan.
        public var again: [String]

        /// - Parameter placeIDs: What `upsert_place` answered, in the options' order.
        public init(_ draft: PlanDraft, placeIDs: [SharedPlace.ID]) {
            plan = draft.id.rawValue.lowercased()
            startsAt = SupabaseRows.text(draft.startsAt)
            options = zip(draft.options, placeIDs).map { SpotArgument($0.spot, id: $0.id, placeID: $1) }
            people = draft.people.map { $0.rawValue.lowercased() }
            again = (draft.again ?? []).map { $0.rawValue.lowercased() }
        }

        private enum CodingKeys: String, CodingKey {
            case plan = "p_plan"
            case startsAt = "p_starts_at"
            case options = "p_options"
            case people = "p_people"
            case again = "p_again"
        }
    }

    /// The arguments of `answer_plan`.
    public struct AnswerArguments: Encodable, Hashable, Sendable {
        public var plan: String
        public var answer: String
        public var votes: [String]

        public init(_ plan: SharedPlan.ID, _ answer: SharedPlan.Answer, votes: [SharedPlan.Option.ID]) {
            self.plan = plan.rawValue.lowercased()
            self.answer = answer.rawValue
            self.votes = votes.map { $0.rawValue.lowercased() }
        }

        private enum CodingKeys: String, CodingKey {
            case plan = "p_plan"
            case answer = "p_answer"
            case votes = "p_votes"
        }
    }

    /// The arguments of `settle_plan`.
    public struct SettleArguments: Encodable, Hashable, Sendable {
        public var plan: String
        public var option: String

        public init(_ plan: SharedPlan.ID, _ option: SharedPlan.Option.ID) {
            self.plan = plan.rawValue.lowercased()
            self.option = option.rawValue.lowercased()
        }

        private enum CodingKeys: String, CodingKey {
            case plan = "p_plan"
            case option = "p_option"
        }
    }

    /// The argument of `cancel_plan` and `leave_plan`.
    public struct PlanArgument: Encodable, Hashable, Sendable {
        public var plan: String

        public init(_ id: SharedPlan.ID) { plan = id.rawValue.lowercased() }

        private enum CodingKeys: String, CodingKey { case plan = "p_plan" }
    }

    /// The arguments of `say_in_plan`.
    public struct PlanLineArguments: Encodable, Hashable, Sendable {
        public var plan: String
        public var line: String
        public var text: String

        public init(_ draft: PlanLineDraft) {
            plan = draft.planID.rawValue.lowercased()
            line = draft.id.rawValue.lowercased()
            text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private enum CodingKeys: String, CodingKey {
            case plan = "p_plan"
            case line = "p_id"
            case text = "p_text"
        }
    }

    /// The argument of `remove_plan_line`.
    public struct PlanLineArgument: Encodable, Hashable, Sendable {
        public var line: String

        public init(_ id: PlanLine.ID) { line = id.rawValue.lowercased() }

        private enum CodingKeys: String, CodingKey { case line = "p_id" }
    }

    /// The arguments of `leave_note`. The label and the spot are left out
    /// when there are none, and the function then takes them as nothing.
    public struct NoteArguments: Encodable, Hashable, Sendable {
        public var note: String
        public var reader: String
        public var place: String
        public var text: String
        public var placeLabel: String?
        public var latitude: Double?
        public var longitude: Double?

        public init(_ draft: NoteDraft, placeID: SharedPlace.ID) {
            let spot = SpotArgument(draft.spot, placeID: placeID)
            note = draft.id.rawValue.lowercased()
            reader = draft.readerID.rawValue.lowercased()
            place = spot.placeID
            text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            placeLabel = spot.placeLabel
            latitude = spot.latitude
            longitude = spot.longitude
        }

        private enum CodingKeys: String, CodingKey {
            case note = "p_note"
            case reader = "p_reader"
            case place = "p_place"
            case text = "p_text"
            case placeLabel = "p_place_label"
            case latitude = "p_lat"
            case longitude = "p_lng"
        }
    }

    /// The argument of `open_note`, `thank_note` and `remove_note`.
    public struct NoteArgument: Encodable, Hashable, Sendable {
        public var note: String

        public init(_ id: LeftNote.ID) { note = id.rawValue.lowercased() }

        private enum CodingKeys: String, CodingKey { case note = "p_note" }
    }

    /// The arguments of `send_reply`.
    public struct ReplyArguments: Encodable, Hashable, Sendable {
        public var reply: String
        public var visit: String
        public var guest: String
        public var text: String

        public init(_ draft: ReplyDraft) {
            reply = draft.id.rawValue.lowercased()
            visit = draft.visitID.rawValue.lowercased()
            guest = draft.guestID.rawValue.lowercased()
            text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private enum CodingKeys: String, CodingKey {
            case reply = "p_reply"
            case visit = "p_visit"
            case guest = "p_guest"
            case text = "p_text"
        }
    }

    /// The argument of `remove_reply`.
    public struct ReplyArgument: Encodable, Hashable, Sendable {
        public var reply: String

        public init(_ id: VisitReply.ID) { reply = id.rawValue.lowercased() }

        private enum CodingKeys: String, CodingKey { case reply = "p_reply" }
    }

    /// The argument of `set_favourites`: all of them, in order.
    public struct FavouritesArguments: Encodable, Hashable, Sendable {
        public var places: [SpotArgument]

        public init(_ spots: [TogetherPlace], placeIDs: [SharedPlace.ID]) {
            places = zip(spots, placeIDs).map { SpotArgument($0, placeID: $1) }
        }

        private enum CodingKeys: String, CodingKey { case places = "p_places" }
    }
}

// MARK: - What the phone reads

extension SupabaseRows {
    /// Where a plan, a note or a favourite is: the same four keys in each.
    struct SpotRow: Decodable {
        var place: PlaceRow
        var placeLabel: String?
        var latitude: Double?
        var longitude: Double?

        var spot: TogetherPlace {
            TogetherPlace(
                place: place.place, label: placeLabel,
                photoSpot: latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } }
            )
        }

        private enum CodingKeys: String, CodingKey {
            case place
            case placeLabel = "place_label"
            case latitude = "lat"
            case longitude = "lng"
        }
    }

    struct PlanRow: Decodable {
        struct Option: Decodable {
            var id: String
            var spot: SpotRow

            private enum CodingKeys: String, CodingKey { case id }

            init(from decoder: any Decoder) throws {
                id = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .id)
                spot = try SpotRow(from: decoder)
            }
        }

        struct Person: Decodable {
            var profile: ProfileRow
            var answer: String?
            var votes: [String]
            var askedAt: Timestamp
            var answeredAt: Timestamp?

            private enum CodingKeys: String, CodingKey {
                case profile, answer, votes
                case askedAt = "asked_at"
                case answeredAt = "answered_at"
            }
        }

        struct Line: Decodable {
            var id: String
            var authorID: String
            var text: String
            var at: Timestamp

            private enum CodingKeys: String, CodingKey {
                case id, text, at
                case authorID = "author_id"
            }
        }

        var id: String
        var ownerID: String
        var startsAt: Timestamp
        var status: String
        var settledOptionID: String?
        var updatedAt: Timestamp
        var options: [Option]
        var people: [Person]
        /// A server from before there were lines has none.
        var lines: [Line]?

        /// A state this version doesn't know isn't shown.
        var plan: SharedPlan? {
            SharedPlan.Status(rawValue: status).map { status in
                SharedPlan(
                    id: .init(id), ownerID: .init(ownerID), startsAt: startsAt.date, status: status, settledOptionID: settledOptionID.map { .init($0) },
                    updatedAt: updatedAt.date, options: options.map { .init(id: .init($0.id), spot: $0.spot.spot) },
                    people: people.map { person in
                        .init(
                            profile: person.profile.profile, answer: person.answer.flatMap(SharedPlan.Answer.init(rawValue:)),
                            votes: person.votes.map { .init($0) }, askedAt: person.askedAt.date, answeredAt: person.answeredAt?.date
                        )
                    },
                    lines: (lines ?? []).map { PlanLine(id: .init($0.id), authorID: .init($0.authorID), text: $0.text, at: $0.at.date) }
                )
            }
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case ownerID = "owner_id"
            case startsAt = "starts_at"
            case status
            case settledOptionID = "settled_option_id"
            case updatedAt = "updated_at"
            case options, people, lines
        }
    }

    struct NoteRow: Decodable {
        var id: String
        var author: ProfileRow
        var reader: ProfileRow
        var spot: SpotRow
        var text: String?
        var createdAt: Timestamp
        var openedAt: Timestamp?
        var thankedAt: Timestamp?

        var note: LeftNote {
            LeftNote(
                id: .init(id), author: author.profile, reader: reader.profile, spot: spot.spot, text: text, createdAt: createdAt.date,
                openedAt: openedAt?.date, thankedAt: thankedAt?.date
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id, author, reader, text
            case createdAt = "created_at"
            case openedAt = "opened_at"
            case thankedAt = "thanked_at"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            author = try container.decode(ProfileRow.self, forKey: .author)
            reader = try container.decode(ProfileRow.self, forKey: .reader)
            text = try container.decodeIfPresent(String.self, forKey: .text)
            createdAt = try container.decode(Timestamp.self, forKey: .createdAt)
            openedAt = try container.decodeIfPresent(Timestamp.self, forKey: .openedAt)
            thankedAt = try container.decodeIfPresent(Timestamp.self, forKey: .thankedAt)
            spot = try SpotRow(from: decoder)
        }
    }

    struct ReplyRow: Decodable {
        var id: String
        var visitID: String
        var guestID: String
        var senderID: String
        var text: String
        var createdAt: Timestamp

        var reply: VisitReply {
            VisitReply(
                id: .init(id), visitID: .init(visitID), guestID: .init(guestID), senderID: .init(senderID), text: text, createdAt: createdAt.date
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case visitID = "visit_id"
            case guestID = "guest_id"
            case senderID = "sender_id"
            case text
            case createdAt = "created_at"
        }
    }

    struct FavouriteRow: Decodable {
        var userID: String
        var position: Int
        var spot: SpotRow

        var favourite: Favourite { Favourite(userID: .init(userID), position: position, spot: spot.spot) }

        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case position
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            userID = try container.decode(String.self, forKey: .userID)
            position = try container.decode(Int.self, forKey: .position)
            spot = try SpotRow(from: decoder)
        }
    }

    struct TogetherPage: Decodable {
        var plans: [PlanRow]
        var notes: [NoteRow]
        var replies: [ReplyRow]
        var favourites: [FavouriteRow]
        /// A server from before it was told has none.
        var plansWithBlocked: [String]?
        var serverTime: Timestamp

        var together: Together {
            Together(
                plans: plans.compactMap(\.plan), notes: notes.map(\.note), replies: replies.map(\.reply), favourites: favourites.map(\.favourite),
                plansWithBlocked: Set((plansWithBlocked ?? []).map { SharedPlan.ID($0) }), serverTime: serverTime.date
            )
        }

        private enum CodingKeys: String, CodingKey {
            case plans, notes, replies, favourites
            case plansWithBlocked = "plans_with_blocked"
            case serverTime = "server_time"
        }
    }

    /// The answer of `together`.
    public static func together(from data: Data) throws -> Together {
        try JSONDecoder().decode(TogetherPage.self, from: data).together
    }

    /// The answer of `open_note`: what it says.
    public static func noteText(from data: Data) throws -> String {
        try JSONDecoder().decode(String.self, from: data)
    }
}
