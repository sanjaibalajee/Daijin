import AVFoundation
import DaijinCore
import PhotosUI
import SwiftUI
import Vision
import VisionKit

/// Reads the code on a friend's screen, or in a picture somebody was sent.
/// Only an invitation is taken; what any other code says goes nowhere, and a
/// picture is read on this iPhone and not kept.
struct ScanPane: View {
    var onRead: (FriendInvite) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera = Camera.starting
    @State private var words = Self.ask
    @State private var isDone = false
    @State private var misses = 0
    @State private var reads = 0
    @State private var picked: PhotosPickerItem?

    private enum Camera { case starting, ready, refused, unsupported }

    private static let ask = "Point at a friend’s code"

    var body: some View {
        VStack(spacing: Space.medium) {
            ZStack {
                switch camera {
                case .starting: Color.clear
                case .ready:
                    CodeScanner(onRead: read) { camera = .unsupported }
                        .background(Color.black)
                        .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                        .accessibilityHidden(true)
                case .refused:
                    wayOut("The camera is off for Daijin") {
                        Button {
                            if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                        } label: {
                            Text("Open Settings").fontWeight(.semibold).padding(.horizontal, Space.medium).frame(minHeight: Row.target)
                        }
                        .prominentAction()
                        .buttonBorderShape(.capsule)
                    }
                    .accessibilityIdentifier("scan-refused")
                case .unsupported:
                    // Its Camera app opens the same code in Daijin.
                    wayOut("Codes can’t be read here. Use the Camera app instead.") { EmptyView() }.accessibilityIdentifier("scan-unsupported")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Under the picture, and without one only what was wrong with a photo.
            if camera == .ready || words != Self.ask {
                Text(words)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier("scan-words")
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.small)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .motion(Motion.fade, value: words)
        .bottomAction {
            let target = Row.target
            PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .compatible) {
                Text("Choose a photo").frame(maxWidth: .infinity, minHeight: target).contentShape(.rect)
            }
            .accessibilityHint("Reads a code from a picture you were sent")
            .accessibilityIdentifier("scan-photo")
        }
        .sensoryFeedback(Haptic.selection, trigger: misses)
        .sensoryFeedback(Haptic.saved, trigger: reads)
        .task { await prepare() }
        // Back from the iPhone's settings.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, camera == .refused { Task { await prepare() } }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            // The same one can be chosen again.
            picked = nil
            Task { await look(in: item) }
        }
        // The words go back once the other code was put away.
        .task(id: misses) {
            guard misses > 0 else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            words = Self.ask
        }
        // Whoever the code led to may be nobody. Then the next one is read.
        .task(id: reads) {
            guard reads > 0 else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            isDone = false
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
        case .notDetermined:
            let isAllowed = await SystemQuestion.during { await AVCaptureDevice.requestAccess(for: .video) }
            camera = isAllowed ? .ready : .refused
        default: camera = .refused
        }
    }

    private func read(_ text: String) {
        guard !isDone else { return }
        switch ScannedCode(text, host: FriendInvite.hostOfThisBuild, own: app.social.handle) {
        case .invite(let invite):
            isDone = true
            reads += 1
            onRead(invite)
        case .own: say("That’s your own code")
        case .other: say("That isn’t a Daijin code")
        }
    }

    private func look(in item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return say("That photo couldn’t be opened") }
        let codes = await Self.codes(in: data)
        // Among several the invitation is the one that counts.
        let invitation = codes.first { ScannedCode($0, host: FriendInvite.hostOfThisBuild, own: app.social.handle) != .other }
        guard let code = invitation ?? codes.first else { return say("There’s no code in that photo") }
        read(code)
    }

    @concurrent
    private nonisolated static func codes(in data: Data) async -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(data: data).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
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
            for _ in 0..<30 where scanner.viewIfLoaded?.window == nil { try? await Task.sleep(for: .milliseconds(100)) }
            do { try scanner.startScanning() } catch { coordinator.scanner.onLost() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) { context.coordinator.scanner = self }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        (controller as? DataScannerViewController)?.stopScanning()
    }
}

#if DEBUG
/// `-friendsScreen scan` opens the scanner. `-scanShows refused` or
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
