import AVKit
import DaijinCore
import SwiftUI

/// The camera, the look before keeping, where it was if nobody knows, and a
/// stamp where one was earned. Black in both modes, with the photo as the only picture on it.
struct CaptureView: View {
    @Bindable var session: CaptureSession
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var travel
    /// The stage whose photo has arrived. `nil` until the first one stands.
    @State private var arrived: CaptureSession.Stage?

    /// Between two stages the photo is on its way, and drawn by `traveller` alone.
    private var isTravelling: Bool {
        arrived != nil && arrived != session.stage && session.image != nil && !reduceMotion
    }

    var body: some View {
        ZStack {
            switch session.stage {
            case .camera: CameraStage(session: session).uncovered(at: session.step)
            case .look: LookStage(session: session).uncovered(at: session.step)
            case .place: WhereStage(session: session).uncovered(at: session.step)
            case .stamp: StampStage(session: session).uncovered(at: session.step)
            }
            traveller
        }
        .environment(\.photoTravel, PhotoTravel(namespace: travel, stage: session.stage, isUnderway: isTravelling))
        .motion(Motion.move, value: session.stage)
        // Behind the stages, not among them: a later stage lies lower than an earlier one.
        .background { Color.black.ignoresSafeArea() }
        // Black whatever the iPhone is set to.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tint(.white)
        .task { await session.prepare() }
        .task(id: session.stage) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            arrived = session.stage
        }
        .onChange(of: app.locator.access) { _, access in
            if access == .allowed { session.locationAllowed() }
        }
        // Back from a call, another app or the iPhone's settings.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await session.resumeCamera() } } else { session.saveDraft() }
        }
        .sensoryFeedback(Haptic.shutter, trigger: session.shots)
        .sensoryFeedback(Haptic.failed, trigger: session.keepProblem) { _, problem in problem != nil }
        // VoiceOver starts over on the new stage, also when a stamp has come.
        .onChange(of: session.stage) { AccessibilityNotification.ScreenChanged().post() }
        .presentsProblems()
    }

    private static let blank = UIGraphicsImageRenderer(size: CGSize(width: 3, height: 4)).image { _ in }

    /// The one photo of a capture, going from the viewfinder to the look and on
    /// to its stamp. The stages fade under it and it never does, so it doesn't
    /// darken on the way. It always lies on the photo of the stage in front, and
    /// only shows while that changes.
    private var traveller: some View {
        // An image is always there, if a clear one of a photo's shape: put in at
        // the last moment it would stand at the end of the way from the start.
        Color.clear
            .overlay { Image(uiImage: session.image ?? Self.blank).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            // Shown and hidden at once. Only the way there is animated.
            .animation(nil) { $0.opacity(isTravelling ? 1 : 0) }
            .matchedGeometryEffect(id: session.stage, in: travel, isSource: false)
            .zIndex(1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// A stage of the capture screen. It stands whole from its first frame,
    /// and the one before it fades away on top of it. Fading both would leave
    /// an empty black screen for as long as the new one takes to draw, which
    /// after Keep is while the map and the journal load the new visit.
    ///
    /// - Parameter step: How many stages came before. Each lies under the last.
    func uncovered(at step: Int) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Color.black.ignoresSafeArea() }
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
            .zIndex(-Double(step))
    }
}

private extension EnvironmentValues {
    @Entry var photoTravel: PhotoTravel?
}

/// Where the photo is going, and whether it is on its way.
private struct PhotoTravel {
    var namespace: Namespace.ID
    var stage: CaptureSession.Stage
    var isUnderway: Bool
}

/// The place of the photo on one stage. While the photo is on its way there
/// the place is empty.
private struct TravellingPhoto: ViewModifier {
    var stage: CaptureSession.Stage
    @Environment(\.photoTravel) private var travel

    func body(content: Content) -> some View {
        if let travel {
            content
                .animation(nil) { $0.opacity(travel.isUnderway && travel.stage == stage ? 0 : 1) }
                .matchedGeometryEffect(id: stage, in: travel.namespace)
        } else {
            content
        }
    }
}

// MARK: - The camera

private struct CameraStage: View {
    @Bindable var session: CaptureSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The ring and the time run with the clock: each second, or each
        // minute for someone who asked for less movement.
        TimelineView(.periodic(from: .now, by: reduceMotion ? 20 : 1)) { clock in
            let left = session.remaining(at: clock.date)
            VStack(spacing: 0) {
                top(left)
                Spacer(minLength: Space.small)
                Viewfinder(session: session)
                    .padding(.horizontal, Space.small)
                lenses
                    .padding(.vertical, Space.small)
                Spacer(minLength: 0)
                controls(left)
            }
            .padding(.top, Space.small)
            .padding(.bottom, Space.medium)
        }
        // Controls on a camera stay the size of a bar's. Held down, each shows itself large.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityAction(.escape) { session.close() }
        // The volume buttons and the Camera Control take the photo too.
        .onCameraCaptureEvent(isEnabled: session.cameraState == .ready) { event in
            if event.phase == .ended { Task { await session.take() } }
        }
    }

    /// Close on the left, and in the middle where this is and how long is left.
    private func top(_ left: TimeInterval) -> some View {
        HStack(spacing: Space.small) {
            GlassCircle("Close", symbol: "xmark") { session.close() }
                .staysUpright()
                .accessibilityIdentifier("capture-close")
            Spacer(minLength: 0)
            if session.place != nil || left > 0 {
                // A long name has the line to itself, with the time under it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.small) { heading(left) }
                    VStack(spacing: 0) { heading(left) }
                }
                .accessibilityShowsLargeContentViewer { Text(spokenHeading(left)) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenHeading(left))
                .accessibilityIdentifier("capture-heading")
            }
            Spacer(minLength: 0)
            // Keeps the middle in the middle.
            Color.clear.frame(width: Row.target, height: Row.target).accessibilityHidden(true)
        }
        .padding(.horizontal, Space.page)
    }

    @ViewBuilder
    private func heading(_ left: TimeInterval) -> some View {
        if let place = session.place {
            Text(place.name).fontWeight(.semibold).foregroundStyle(.white).lineLimit(1)
        }
        if left > 0 {
            Text(TimeLeft.clock(left, steps: reduceMotion))
                .type(.sub)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                .motion(Motion.quick, value: Int(left))
                .fixedSize()
        }
    }

    private func spokenHeading(_ left: TimeInterval) -> String {
        [session.place?.name, left > 0 ? TimeLeft.spoken(left) : nil].compactMap(\.self).joined(separator: ", ")
    }

    /// How close, in the middle, and beside it the photo there was before.
    private var lenses: some View {
        ZStack {
            if session.cameraState == .ready, session.status.zoomSteps.count > 1 { ZoomSteps(session: session).fades() }
            HStack {
                if let last = session.last { lastPhoto(last).fades() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.page)
        }
        .frame(minHeight: Row.target)
        .motion(Motion.fade, value: session.last == nil)
        .motion(Motion.fade, value: session.status.zoomSteps)
    }

    private func lastPhoto(_ last: CaptureSession.Last) -> some View {
        Button { session.useLast() } label: {
            Image(uiImage: last.image)
                .resizable()
                .scaledToFill()
                .frame(width: 33, height: Row.target)
                .clipShape(.rect(cornerRadius: Radius.small, style: .continuous))
                .staysUpright()
                .padding(.trailing, Space.small)
                .frame(minWidth: Row.target, minHeight: Row.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityShowsLargeContentViewer { Text("Use the last photo") }
        .accessibilityLabel("Use the last photo")
        .accessibilityHint("Goes back to it, not kept yet")
        .accessibilityIdentifier("capture-last")
    }

    private func controls(_ left: TimeInterval) -> some View {
        HStack(spacing: 0) {
            GlassCircle("Flash, \(session.flash.name)", symbol: session.flash.symbol) { session.flash = session.flash.next }
                .staysUpright()
                .disabled(!session.status.hasFlash)
                .opacity(session.status.hasFlash ? 1 : 0.35)
                .accessibilityIdentifier("capture-flash")
            Spacer(minLength: Space.medium)
            ShutterButton(share: session.window == nil ? nil : left / CaptureWindow.length) {
                Task { await session.take() }
            }
            .disabled(session.cameraState != .ready || session.isTaking)
            // It comes in when the camera is live.
            .opacity(session.cameraState == .ready ? 1 : 0.3)
            .motion(Motion.fade, value: session.cameraState)
            .accessibilityLabel("Take photo")
            .accessibilityValue(left > 0 ? TimeLeft.spoken(left) : "")
            .accessibilityIdentifier("shutter")
            Spacer(minLength: Space.medium)
            GlassCircle("Switch camera", symbol: "arrow.triangle.2.circlepath") { Task { await session.flip() } }
                .staysUpright()
                .disabled(!session.status.canFlip)
                .opacity(session.status.canFlip ? 1 : 0.35)
                .accessibilityValue(session.status.lens == .front ? "Front" : "Back")
                .accessibilityIdentifier("capture-flip")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Space.extraLarge + Space.small)
    }
}

/// 0.5, 1 and 2, with the number a pinch came to in the place of the nearest.
private struct ZoomSteps: View {
    var session: CaptureSession
    @State private var picks = 0

    var body: some View {
        let steps = session.status.zoomSteps, zoom = session.status.zoom
        // The lens it is on: the longest that isn't beyond where the zoom stands.
        let current = steps.last { $0 <= zoom + 0.01 } ?? steps.first
        HStack(spacing: 0) {
            ForEach(steps, id: \.self) { step in
                let isOn = step == current
                Button {
                    session.zoom(to: step, isGliding: !UIAccessibility.isReduceMotionEnabled)
                    picks += 1
                } label: {
                    Text(isOn ? Self.written(zoom) + "×" : Self.written(step))
                        .font(TextRole.stamp.font)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(isOn ? Color.persimmon : .white)
                        .frame(minWidth: Row.target, minHeight: Row.target)
                        .contentShape(.rect)
                }
                .buttonStyle(ChipStyle())
                .accessibilityLabel("Zoom \(Self.written(isOn ? zoom : step))")
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("zoom-\(Self.written(step))")
            }
        }
        .padding(.horizontal, Space.half)
        .floatingSurface(isInteractive: true)
        .sensoryFeedback(Haptic.selection, trigger: picks)
    }

    /// "0.5", "1", "1.4".
    private static func written(_ zoom: CGFloat) -> String {
        Double(zoom).formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// What the camera sees: upright 3:4 with radius 20. A pinch goes closer, a tap
/// makes that spot sharp and bright and shows a ring there for a moment.
private struct Viewfinder: View {
    var session: CaptureSession
    /// The zoom when two fingers came down.
    @State private var pinched: CGFloat?
    @State private var aim: Aim?
    @Environment(\.openURL) private var openURL

    private struct Aim: Equatable {
        var point: CGPoint
        var count: Int
    }

    var body: some View {
        // Black like the page, so there is nothing to see until the picture comes in.
        Color.black
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                switch session.preview {
                case .live(let feed): CameraLayer(feed: feed) { focus(at: $1, shown: $0) }
                case .still(let image): Image(uiImage: image).resizable().scaledToFill().scaleEffect(max(1, session.status.zoom)).fades()
                case nil: EmptyView()
                }
            }
            .overlay {
                if case .still = session.preview {
                    Color.clear.contentShape(.rect).onTapGesture { focus(at: CGPoint(x: 0.5, y: 0.5), shown: $0) }
                }
            }
            .overlay { if let aim { FocusRing().position(aim.point).id(aim.count) } }
            .gesture(pinch)
            .motion(Motion.fade, value: session.preview != nil)
            // From one lens to the other through black.
            .overlay { Color.black.opacity(session.isFlipping ? 1 : 0).motion(Motion.fade, value: session.isFlipping) }
            .overlay { problem }
            // The blink of a shutter.
            .overlay { Color.black.opacity(session.isTaking ? 0.6 : 0).motion(Motion.fade, value: session.isTaking) }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            .modifier(TravellingPhoto(stage: .camera))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Viewfinder")
            .accessibilityIdentifier("viewfinder")
    }

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { value in
                let start = pinched ?? session.status.zoom
                pinched = start
                session.zoom(to: start * value.magnification)
            }
            .onEnded { _ in pinched = nil }
    }

    /// - Parameters:
    ///   - point: On the lens, for the camera.
    ///   - shown: On screen, for the ring.
    private func focus(at point: CGPoint, shown: CGPoint) {
        guard session.cameraState == .ready, !session.isTaking else { return }
        aim = Aim(point: shown, count: (aim?.count ?? 0) + 1)
        session.focus(at: point)
    }

    @ViewBuilder
    private var problem: some View {
        switch session.cameraState {
        case .refused:
            wayOn("The camera is off for Daijin", action: "Open Settings") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            .accessibilityIdentifier("camera-refused")
        case .unavailable:
            wayOn("The camera can’t be used right now", action: "Try again") { Task { await session.resumeCamera() } }
                .accessibilityIdentifier("camera-unavailable")
        case .starting, .ready:
            EmptyView()
        }
    }

    /// Why there is no picture, and the one thing to do about it.
    private func wayOn(_ problem: String, action: String, _ act: @escaping () -> Void) -> some View {
        VStack(spacing: Space.medium) {
            CatView(pose: .camera).frame(width: 156)
            Text(problem).foregroundStyle(Color.secondaryInk).multilineTextAlignment(.center)
            Button(action: act) {
                Text(action).fontWeight(.semibold).padding(.horizontal, Space.medium).frame(minHeight: Row.target)
            }
            .prominentAction(.white, ink: .black)
            .buttonBorderShape(.capsule)
        }
        .padding(Space.large)
        .accessibilityElement(children: .contain)
    }
}

/// Where the camera looks now: it closes in on the spot and is gone in a second.
private struct FocusRing: View {
    @State private var isThere = false
    @State private var isGone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .strokeBorder(Color.persimmon, lineWidth: 2)
            .frame(width: 76, height: 76)
            .scaleEffect(isThere || reduceMotion ? 1 : 1.4)
            .opacity(isThere && !isGone ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                withAnimation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion)) { isThere = true }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                withAnimation(Motion.fade) { isGone = true }
            }
    }
}

/// The live picture, in the layer made for it. It fades in with its first
/// frame, which comes a moment after the camera says it runs.
private struct CameraLayer: UIViewRepresentable {
    var feed: CameraFeed
    /// The spot on screen, and the same on the lens.
    var onTap: (CGPoint, CGPoint) -> Void

    final class Backing: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
        private var watch: NSKeyValueObservation?
        var onTap: ((CGPoint, CGPoint) -> Void)?

        func listenForTaps() {
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        }

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            guard let preview else { return }
            let point = tap.location(in: self)
            onTap?(point, preview.captureDevicePointConverted(fromLayerPoint: point))
        }

        func waitForPicture() {
            alpha = 0
            watch = preview?.observe(\.isPreviewing, options: [.initial, .new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                Task { @MainActor in self?.show() }
            }
        }

        private func show() {
            guard watch != nil else { return }
            watch = nil
            Motion.animate(Motion.fade) { self.alpha = 1 }
        }
    }

    func makeUIView(context: Context) -> Backing {
        let view = Backing()
        view.backgroundColor = .black
        view.preview?.videoGravity = .resizeAspectFill
        view.preview?.session = feed.session
        view.waitForPicture()
        view.listenForTaps()
        view.onTap = onTap
        return view
    }

    func updateUIView(_ view: Backing, context: Context) {
        view.onTap = onTap
        if view.preview?.session !== feed.session { view.preview?.session = feed.session }
    }
}

/// The white shutter. Its ring is persimmon while a payment's half hour runs,
/// and shows how much of it is left.
private struct ShutterButton: View {
    /// What is left of the window, from 1 down to 0. `nil` without one.
    var share: Double?
    var action: () -> Void

    static let side: CGFloat = 84
    private static let line: CGFloat = 4

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.white.opacity(share == nil ? 1 : 0.28), lineWidth: Self.line)
                if let share {
                    Circle()
                        .inset(by: Self.line / 2)
                        .trim(from: 0, to: min(1, max(0, share)))
                        .stroke(Color.persimmon, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                        // From twelve o'clock, like a clock's hand.
                        .rotationEffect(.degrees(-90))
                }
                Circle().fill(.white).padding(Self.line + 4)
            }
            .frame(width: Self.side, height: Self.side)
            .contentShape(.circle)
        }
        .buttonStyle(ShutterStyle())
    }
}

private struct ShutterStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// How the time left in a window is written and spoken.
enum TimeLeft {
    /// "23:41" while it ticks, "24 min" where it moves in steps.
    static func clock(_ seconds: TimeInterval, steps: Bool) -> String {
        if steps { return "\(minutes(seconds)) min" }
        let whole = max(0, Int(seconds.rounded(.up)))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    static func minutes(_ seconds: TimeInterval) -> Int { max(1, Int((seconds / 60).rounded(.up))) }

    static func spoken(_ seconds: TimeInterval) -> String {
        let minutes = minutes(seconds)
        return minutes == 1 ? "1 minute left" : "\(minutes) minutes left"
    }
}

/// The photo just taken: upright 3:4 with radius 20, and nothing drawn on it.
struct CapturedPhoto: View {
    var image: UIImage
    var place: String?
    var stage: CaptureSession.Stage

    var body: some View {
        Color.surfaceRaised
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            .modifier(TravellingPhoto(stage: stage))
            .accessibilityElement()
            .accessibilityLabel(place.map { "Photo, \($0)" } ?? "Photo")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("captured-photo")
    }
}
