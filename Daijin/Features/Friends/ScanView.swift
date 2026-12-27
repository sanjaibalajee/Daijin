import AVFoundation
import DaijinCore
import SwiftUI
import Vision
import VisionKit

/// Reads the code on a friend's screen. Black in both modes, like the camera.
/// Only an invitation is taken; what any other code says goes nowhere.
struct ScanView: View {
    /// The invitation that was read. The scanner closes itself.
    var onRead: (FriendInvite) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera = Camera.starting
    @State private var words = Self.ask
    @State private var isDone = false
    @State private var misses = 0

    private enum Camera { case starting, ready, refused, unsupported }

    private static let ask = "Point at a friend’s code"

    var body: some View {
        ZStack {
            switch camera {
            case .starting: EmptyView()
            case .ready: CodeScanner(onRead: read) { camera = .unsupported }.ignoresSafeArea().accessibilityHidden(true)
            case .refused:
                wayOut("The camera is off for Daijin") {
                    Button {
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    } label: {
                        Text("Open Settings").fontWeight(.semibold).padding(.horizontal, Space.medium).frame(minHeight: Row.target)
                    }
                    .prominentAction(.white, ink: .black)
                    .buttonBorderShape(.capsule)
                }
                .accessibilityIdentifier("scan-refused")
            case .unsupported:
                // Its Camera app opens the same code in Daijin.
                wayOut("Codes can’t be read here. Use the Camera app instead.") { EmptyView() }.accessibilityIdentifier("scan-unsupported")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.ignoresSafeArea() }
        .overlay(alignment: .topLeading) {
            GlassCircle("Close", symbol: "xmark") { dismiss() }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.small)
                .accessibilityIdentifier("scan-close")
        }
        .overlay(alignment: .bottom) {
            if camera == .ready {
                Text(words)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Space.medium)
                    .frame(minHeight: Row.target)
                    .floatingSurface()
                    .padding(Space.page)
                    .accessibilityIdentifier("scan-words")
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tint(.white)
        .sensoryFeedback(Haptic.selection, trigger: misses)
        .task { await prepare() }
        // Back from the iPhone's settings.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, camera == .refused { Task { await prepare() } }
        }
        // The words go back once the other code was put away.
        .task(id: misses) {
            guard misses > 0 else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            words = Self.ask
        }
    }

    private func wayOut(_ problem: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: Space.medium) {
            CatView(pose: .camera).frame(width: 156)
            Text(problem).foregroundStyle(Color.secondaryInk).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            action()
        }
        .padding(Space.large)
        .accessibilityElement(children: .contain)
    }

    private func prepare() async {
        #if DEBUG
        if let pretend = ScanDebug.shows {
            switch pretend {
            case "refused": camera = .refused
            case "unsupported": camera = .unsupported
            default:
                // No camera: the page as it is with one, and then the code.
                camera = .ready
                try? await Task.sleep(for: .seconds(1))
                read(pretend)
            }
            return
        }
        #endif
        guard DataScannerViewController.isSupported else { return camera = .unsupported }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = .ready
        case .notDetermined: camera = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .refused
        default: camera = .refused
        }
    }

    private func read(_ text: String) {
        guard !isDone else { return }
        switch ScannedCode(text, host: FriendInvite.hostOfThisBuild, own: app.social.handle) {
        case .invite(let invite):
            isDone = true
            onRead(invite)
            dismiss()
        case .own: say("That’s your own code")
        case .other: say("That isn’t a Daijin code")
        }
    }

    private func say(_ line: String) {
        words = line
        misses += 1
        AccessibilityNotification.Announcement(line).post()
    }
}

/// Apple's scanner, for QR codes only.
private struct CodeScanner: UIViewControllerRepresentable {
    var onRead: (String) -> Void
    /// The camera went, or never started.
    var onLost: () -> Void

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var scanner: CodeScanner

        init(_ scanner: CodeScanner) { self.scanner = scanner }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let text = code.payloadStringValue { scanner.onRead(text) }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            scanner.onLost()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIViewController {
        #if DEBUG
        // The scanner can't be made where there is none, such as in the Simulator.
        guard DataScannerViewController.isSupported else { return UIViewController() }
        #endif
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighFrameRateTrackingEnabled: false, isGuidanceEnabled: false, isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        // Once it is on screen: it doesn't start before that.
        let coordinator = context.coordinator
        Task {
            do { try scanner.startScanning() } catch { coordinator.scanner.onLost() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) { context.coordinator.scanner = self }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        (controller as? DataScannerViewController)?.stopScanning()
    }
}

extension View {
    /// The scanner over a page. A code it reads goes the way of an invite link that was opened.
    func scansInvites(_ isOpen: Binding<Bool>) -> some View { modifier(ScansInvites(isOpen: isOpen)) }
}

private struct ScansInvites: ViewModifier {
    @Binding var isOpen: Bool
    @Environment(AppModel.self) private var app
    @State private var invite: FriendInvite?

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isOpen, onDismiss: take) { ScanView { invite = $0 } }
    }

    /// Only once the scanner is gone: a page can't come up under it.
    private func take() {
        guard let read = invite else { return }
        invite = nil
        app.social.take(read)
    }
}

#if DEBUG
/// `-friendsScreen scan` opens the scanner over the invite page. `-scanShows refused` or
/// `unsupported` shows it that way, and any other text is read as if it stood in a code:
/// `-scanShows daijin://add/nikhil`.
enum ScanDebug {
    private static var isSpent = false
    static var shows: String? { UserDefaults.standard.string(forKey: "scanShows") }

    static func takeOpening() -> Bool {
        guard !isSpent, FriendsDebug.screen == "scan" else { return false }
        isSpent = true
        return true
    }
}
#endif
