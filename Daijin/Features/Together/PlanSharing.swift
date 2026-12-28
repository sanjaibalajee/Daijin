import DaijinCore
import EventKitUI
import SwiftUI

/// A plan as the iPhone's calendar takes it. It says what and where, and not
/// with whom: a calendar may be shared with other people.
struct PlanEvent: Identifiable {
    var id: SharedPlan.ID
    var title: String
    var place: String
    var startsAt: Date
    /// Which of the plan's places it names.
    var option: SharedPlan.Option.ID?

    /// A meal takes about this long.
    fileprivate static let length: TimeInterval = 90 * 60

    init(_ plan: PlanItem, at facts: SpotFacts, calendar: Calendar) {
        id = plan.id
        title = "\(Meal(at: plan.startsAt, calendar: calendar).name) at \(facts.name)"
        place = [facts.name, facts.area].compactMap(\.self).joined(separator: ", ")
        startsAt = plan.startsAt
        option = plan.place?.id
    }
}

/// Apple's own sheet for a new event. The user adds it there, so Daijin never
/// asks to see the calendar.
struct EventSheet: UIViewControllerRepresentable {
    var event: PlanEvent
    /// The user added it, and didn't cancel.
    var onSaved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    final class Coordinator: NSObject, @preconcurrency EKEventEditViewDelegate {
        var close: (EKEventEditViewAction) -> Void = { _ in }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) { close(action) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore(), new = EKEvent(eventStore: store)
        new.title = event.title
        new.location = event.place
        new.startDate = event.startsAt
        new.endDate = event.startsAt + PlanEvent.length
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = new
        controller.editViewDelegate = context.coordinator
        context.coordinator.close = { action in
            if action == .saved { onSaved() }
            dismiss()
        }
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}
}

/// What someone without Daijin is sent. There is no field for people in it, so
/// nobody learns from it who else was asked.
struct PlanInvitation: Identifiable {
    var id: SharedPlan.ID
    var title: String
    var moment: String
    var places: String
    /// The same as plain text, with a link to the map.
    var text: String

    init(_ plan: PlanItem, _ app: AppModel) {
        let words = app.planWords
        let spots = (plan.place.map { [$0] } ?? plan.options).map { option in
            let facts = app.social.facts(SharedSpot(option.spot))
            return PlanWords.Spot(name: facts.name, area: facts.area)
        }
        id = plan.id
        title = Meal(at: plan.startsAt, calendar: app.calendar).name
        moment = words.moment(plan.startsAt)
        places = words.places(spots)
        text = words.invitation(plan.startsAt, at: spots)
    }
}

/// The invitation as a picture. Nobody's photo is on it: a friend's isn't the
/// user's to hand on.
private struct PlanPictureCard: View {
    var invitation: PlanInvitation

    static let size = CGSize(width: 360, height: 450)

    var body: some View {
        // Like the other pictures it doesn't follow the reader's text size or appearance.
        VStack(alignment: .leading, spacing: 0) {
            CatArt.friendsTwo.image().resizable().scaledToFit().frame(maxWidth: .infinity).padding(.horizontal, Space.large)
            Spacer(minLength: Space.large)
            Text(invitation.title).font(.system(size: 34, weight: .bold)).lineLimit(1)
            Text(invitation.places).font(.system(size: 20, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.7).padding(.top, Space.half)
            HStack(alignment: .firstTextBaseline) {
                Text(invitation.moment).font(.system(size: 15)).lineLimit(2)
                Spacer(minLength: Space.medium)
                Text(RecapPoster.signature).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Color(white: 0.42))
            .padding(.top, Space.small)
        }
        .padding(Space.large)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    static func render(_ invitation: PlanInvitation, into folder: URL) -> VisitPictureCard.Made? {
        let renderer = ImageRenderer(content: PlanPictureCard(invitation: invitation))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let file = folder.appending(path: "Daijin plan.png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return VisitPictureCard.Made(image: image, file: file)
    }
}

/// The picture as it will be, and the two ways to hand the plan on.
struct SharePlanView: View {
    var invitation: PlanInvitation
    @Environment(\.dismiss) private var dismiss
    @State private var made: VisitPictureCard.Made?
    @State private var hasFailed = false
    @State private var folder = VisitPictureCard.folder(UUID())

    var body: some View {
        NavigationStack {
            Group {
                if hasFailed {
                    CatNote("The picture couldn’t be made", .tornPhoto).accessibilityIdentifier("plan-picture-failed")
                } else {
                    Color.surfaceRaised
                        .aspectRatio(PlanPictureCard.size.width / PlanPictureCard.size.height, contentMode: .fit)
                        .overlay { if let made { Image(uiImage: made.image).resizable().scaledToFit().fades() } }
                        .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                        // The picture is white. On a white page a hairline says where it ends.
                        .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
                        .accessibilityElement()
                        .accessibilityLabel([invitation.title, invitation.places, invitation.moment].joined(separator: ", "))
                        .accessibilityAddTraits(.isImage)
                        .accessibilityIdentifier("plan-picture")
                }
            }
            .padding(.horizontal, Space.page)
            .frame(maxWidth: 480, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            .pageGround()
            .bottomAction {
                VStack(spacing: Space.small) {
                    if let made {
                        ShareLink(item: made.file, preview: SharePreview(invitation.title, image: Image(uiImage: made.image))) { WideLabel("Share") }
                            .prominentAction()
                            .buttonBorderShape(.capsule)
                            .accessibilityIdentifier("plan-send-picture")
                    } else if !hasFailed {
                        // Keeps the picture where it will be once the button is there.
                        WideLabel("Share").hidden().accessibilityHidden(true)
                    }
                    ShareLink(item: invitation.text) {
                        Text("Send as text").frame(maxWidth: .infinity, minHeight: Row.target).contentShape(.rect)
                    }
                    .accessibilityIdentifier("plan-send-text")
                }
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .hasClose { dismiss() }
        }
        .task {
            guard made == nil else { return }
            let picture = PlanPictureCard.render(invitation, into: folder)
            hasFailed = picture == nil
            withAnimation(Motion.fade) { made = picture }
        }
        // Whoever it was shared with has their own copy.
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }
}
