import CoreMotion
import SwiftUI

/// How the phone is held, for the light on a card or a stamp. Runs only while
/// something on screen shines.
@Observable
final class Tilt {
    static let shared = Tilt()

    /// From -1 to 1 each way: how far the phone leans from how it is usually held.
    private(set) var lean = CGSize.zero

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var watchers = 0

    func begin() {
        watchers += 1
        guard watchers == 1, motion.isDeviceMotionAvailable, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let gravity = sample?.gravity else { return }
            let x = min(max(gravity.x / 0.6, -1), 1), y = min(max((gravity.y + 0.7) / 0.6, -1), 1)
            MainActor.assumeIsolated { self?.move(to: CGSize(width: x, height: y)) }
        }
    }

    func end() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        motion.stopDeviceMotionUpdates()
        lean = .zero
    }

    /// Eased, and still while the hand is: a tremble redraws nothing.
    private func move(to target: CGSize) {
        let next = CGSize(width: lean.width + (target.width - lean.width) * 0.25, height: lean.height + (target.height - lean.height) * 0.25)
        guard abs(next.width - lean.width) > 0.004 || abs(next.height - lean.height) > 0.004 else { return }
        lean = next
    }
}

extension View {
    /// Light across a card, a stamp or a cover, moving as the phone is tilted, with a
    /// bright edge where it falls. Still under Reduce Motion.
    ///
    /// Only on drawn things. A photo is never shone on.
    func sheen(in shape: some InsettableShape, strength: Double = 1) -> some View {
        modifier(Sheen(shape: shape, strength: strength))
    }
}

private struct Sheen<S: InsettableShape>: ViewModifier {
    var shape: S
    var strength: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isWatching = false
    /// Not under another page or behind another tab, where nobody sees it shine.
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .overlay { Light(shape: shape, strength: strength, moves: isWatching).allowsHitTesting(false).accessibilityHidden(true) }
            .onAppear {
                isShown = true
                watch(scenePhase == .active)
            }
            .onDisappear {
                isShown = false
                watch(false)
            }
            .onChange(of: scenePhase) { _, phase in watch(isShown && phase == .active) }
    }

    private func watch(_ wanted: Bool) {
        let watches = wanted && !reduceMotion
        guard watches != isWatching else { return }
        isWatching = watches
        if watches { Tilt.shared.begin() } else { Tilt.shared.end() }
    }
}

/// Apart from what it shines on, so that only the light is drawn again.
private struct Light<S: InsettableShape>: View {
    var shape: S
    var strength: Double
    var moves: Bool

    var body: some View {
        let lean = moves ? Tilt.shared.lean : .zero
        let middle = 0.36 + lean.width * 0.42
        ZStack {
            shape.fill(LinearGradient(
                stops: [
                    .init(color: .white.opacity(0), location: 0),
                    .init(color: .white.opacity(0.20 * strength), location: 0.5),
                    .init(color: .white.opacity(0), location: 1),
                ],
                startPoint: UnitPoint(x: middle - 0.38, y: -0.1 + lean.height * 0.2),
                endPoint: UnitPoint(x: middle + 0.38, y: 1.1 + lean.height * 0.2)
            ))
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.55 * strength), .white.opacity(0.06), .white.opacity(0.24 * strength)],
                    startPoint: UnitPoint(x: 0.1 + lean.width * 0.5, y: 0), endPoint: UnitPoint(x: 0.9 + lean.width * 0.5, y: 1)
                ),
                lineWidth: 1
            )
        }
        .blendMode(.plusLighter)
    }
}
