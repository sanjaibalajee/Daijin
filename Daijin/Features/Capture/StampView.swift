import DaijinCore
import SwiftUI

/// What keeping the visit earned: the photo on a piece of paper with the stamp
/// pressed on beside the name, and the cat below. It goes by itself, unless it
/// has something to offer or it is the first photo ever.
struct StampStage: View {
    var session: CaptureSession
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stamp: Stamp.Kind? { session.stamps.first }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: Space.large) { page }.padding(.vertical, Space.medium).padding(.horizontal, Space.page)
                }
            } else {
                VStack(spacing: Space.medium) {
                    Spacer(minLength: 0)
                    page
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.medium)
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StampActions(session: session)
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .background(Color.black)
        }
        .accessibilityAction(.escape) { session.close() }
        .task { await goByItself() }
    }

    /// Long enough to see the stamp land and to read two lines.
    private func goByItself() async {
        guard session.offer == nil, !session.isFirstEver, !voiceOverEnabled, UIView.areAnimationsEnabled else { return }
        do { try await Task.sleep(for: .milliseconds(session.fact == nil ? 2_600 : 3_400)) } catch { return }
        if session.stage == .stamp { session.close() }
    }

    @ViewBuilder
    private var page: some View {
        if session.isFirstEver {
            Text("It’s on your map")
                .type(.display)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
        }
        card.layoutPriority(-1)
        if let audience = session.keptAudience {
            Label(Self.words(for: audience), systemImage: audience.symbol).type(.sub).accessibilityIdentifier("stamp-audience")
        }
        if !typeSize.isAccessibilitySize {
            cat
                .frame(height: 112)
                .background { if session.isFirstEver, !reduceMotion { PawBurst() } }
        }
    }

    // MARK: - The card

    private var card: some View {
        VStack(spacing: Space.medium) {
            if let image = session.image {
                CapturedPhoto(image: image, place: session.place?.name, stage: .stamp)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? 180 : 280)
                    .frame(minHeight: 120)
                    .layoutPriority(-1)
            }
            earned
        }
        .padding(Space.medium)
        .background {
            // Light only on the paper: a photo is never shone on.
            RoundedRectangle(cornerRadius: Radius.photo + Space.row, style: .continuous)
                .fill(Color.ground)
                .sheen(in: .rect(cornerRadius: Radius.photo + Space.row, style: .continuous), strength: 0.7)
        }
        // Paper is paper, and the ink on it is the darker one.
        .environment(\.colorScheme, .light)
    }

    private var earned: some View {
        // Beside the name, or under it where the name needs the whole width.
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.medium))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.medium))
        return line {
            VStack(alignment: typeSize.isAccessibilitySize ? .center : .leading, spacing: 2) {
                Text(session.place?.name ?? "").type(.title).foregroundStyle(Color.primary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(kind).type(.sub)
                if let fact = session.fact { Text(fact).type(.sub).fixedSize(horizontal: false, vertical: true) }
            }
            .multilineTextAlignment(typeSize.isAccessibilitySize ? .center : .leading)
            if stamp != nil {
                StampLanding {
                    session.art.image
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(session.art.ink.color)
                        .frame(width: 92, height: 92)
                        // Pressed on by hand, so never quite straight.
                        .rotationEffect(.degrees(-6))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("stamp-earned")
    }

    private var kind: String {
        switch stamp {
        case .firstVisit: "First visit"
        case .regular: "Five visits"
        case nil: "First photo"
        }
    }

    private var spoken: String {
        let earned = switch stamp {
        case .firstVisit: "first visit stamp"
        case .regular: "regular stamp, five visits"
        case nil: "first photo"
        }
        return [session.place?.name, earned, session.fact].compactMap(\.self).joined(separator: ", ")
    }

    private static func words(for audience: Visit.Audience) -> String {
        switch audience {
        case .friends: "Friends will see this"
        case .closeFriends: "Close friends will see this"
        case .onlyMe: "Only you see this"
        }
    }

    // MARK: - The cat

    /// It dances at the first photo. After that it has what the user had, or
    /// presses the stamp.
    @ViewBuilder
    private var cat: some View {
        if session.isFirstEver {
            CatMotion(.dance)
        } else if let dish = CatArt(having: session.note) {
            CatView(pose: dish)
        } else {
            CatMotion(.stamp)
        }
    }
}

/// Paw prints that jump from behind the cat, once.
private struct PawBurst: View {
    @State private var isOut = false

    /// Where each ends up, how far it turns and in which ink.
    private static let paws: [(x: CGFloat, y: CGFloat, turn: Double, tint: Tint)] = [
        (-128, -10, -34, .honey), (-104, -52, -22, .rose), (-66, -78, -12, .leaf),
        (66, -78, 12, .sea), (104, -52, 22, .persimmon), (128, -10, 34, .iris),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.paws.indices, id: \.self) { index in
                let paw = Self.paws[index]
                Image(systemName: "pawprint.fill")
                    .foregroundStyle(paw.tint.color)
                    .rotationEffect(.degrees(paw.turn))
                    .scaleEffect(isOut ? 1 : 0.2)
                    .offset(x: isOut ? paw.x : 0, y: isOut ? paw.y : 0)
                    .opacity(isOut ? 1 : 0)
                    .animation(Motion.arrive.delay(0.5 + Double(index) * 0.05), value: isOut)
            }
        }
        .onAppear { isOut = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Done; or, once, the reminder that brings the next photo.
private struct StampActions: View {
    var session: CaptureSession
    @Environment(AppModel.self) private var app
    @State private var step: Step
    @State private var isAsking = false
    @State private var isSettingUp = false
    @Environment(\.openURL) private var openURL

    init(session: CaptureSession) {
        self.session = session
        _step = State(initialValue: session.offer == .source ? .needsApplePay : .offered)
    }

    private enum Step {
        case offered
        /// On, and iOS says no.
        case blocked
        /// On, and nothing tells Daijin of a payment yet.
        case needsApplePay
        case done
    }

    var body: some View {
        VStack(spacing: Space.half) {
            if session.offer == nil { done("Done") } else { offer }
        }
        .motion(Motion.fade, value: step)
        .task { if session.offer != nil { app.capture.reminderOffered() } }
        .sheet(isPresented: $isSettingUp) {
            NavigationStack {
                ApplePayView { isSettingUp = false }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isSettingUp = false } } }
            }
        }
        .onChange(of: isSettingUp) { _, isUp in if !isUp, app.wallet.isOn { step = .done } }
        // Allowed meanwhile, in the iPhone's settings.
        .onChange(of: app.capture.reminderIsBlocked) { _, isBlocked in if !isBlocked, step == .blocked { step = .done } }
    }

    @ViewBuilder
    private var offer: some View {
        switch step {
        case .offered:
            WideButton("Remind me after I pay", isBusy: isAsking) { Task { await turnOn() } }
                .accessibilityHint("A notification to take your photo")
                .accessibilityIdentifier("offer-reminder")
            quiet("Not now")
        case .blocked:
            line("Notifications are off for Daijin")
            WideButton("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            quiet("Done")
        case .needsApplePay:
            line("Daijin hears about a payment from Apple Pay")
            WideButton("Set up Apple Pay") { isSettingUp = true }.accessibilityIdentifier("offer-apple-pay")
            quiet("Later")
        case .done:
            line("You’ll be reminded after you pay")
            done("Done")
        }
    }

    private func turnOn() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        await SystemQuestion.during { await app.capture.setReminder(true) }
        await app.permission.check()
        guard !app.capture.reminderIsBlocked else { return step = .blocked }
        step = await app.capture.hearsNothing() ? .needsApplePay : .done
    }

    private func line(_ words: String) -> some View {
        Text(words).type(.sub).multilineTextAlignment(.center).padding(.bottom, Space.half)
    }

    private func quiet(_ title: String) -> some View {
        QuietButton(title) { session.close() }.foregroundStyle(.white).accessibilityIdentifier("stamp-done")
    }

    private func done(_ title: String) -> some View {
        Button { session.close() } label: { WideLabel(title) }
            .prominentAction(.white, ink: .black)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("stamp-done")
    }
}
