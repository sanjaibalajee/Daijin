@preconcurrency import AVFoundation
import DaijinCore
import ImageIO
import UIKit

/// One photo as the camera handed it over. Until the user keeps it, it is only
/// a draft (`CaptureDraft`): no visit has it, and it goes nowhere.
nonisolated struct CameraShot: Sendable {
    /// The file the camera made, HEIC where the iPhone can.
    var data: Data
    var lens: Moment.Lens
    var takenAt: Date
}

enum CameraFlash: String, CaseIterable {
    case off, auto, on

    var next: CameraFlash {
        switch self {
        case .off: .auto
        case .auto: .on
        case .on: .off
        }
    }

    var name: String {
        switch self {
        case .off: "Off"
        case .auto: "Auto"
        case .on: "On"
        }
    }

    var symbol: String {
        switch self {
        case .off: "bolt.slash"
        case .auto: "bolt.badge.automatic"
        case .on: "bolt.fill"
        }
    }
}

nonisolated enum CameraProblem: Error {
    /// The user said no, or the iPhone doesn't let apps use the camera.
    case refused
    /// No camera, or it couldn't be started.
    case unavailable
    /// The shutter was pressed and no photo came back.
    case failed
}

/// What the camera can do right now.
nonisolated struct CameraStatus: Equatable, Sendable {
    var lens = Moment.Lens.back
    var hasFlash = false
    var canFlip = false
    /// As people say it: 1 is the normal lens, 0.5 the wide one.
    var zoom: CGFloat = 1
    var zoomRange: ClosedRange<CGFloat> = 1...1
    /// The steps to choose from. Empty where there is nothing to choose.
    var zoomSteps: [CGFloat] = []
}

/// What the viewfinder shows.
enum CameraPreview {
    /// The live picture of a running session.
    case live(CameraFeed)
    /// A picture standing in for it, where there is no camera.
    case still(UIImage)
}

/// A running session, handed to the viewfinder's layer and to nothing else.
nonisolated struct CameraFeed: @unchecked Sendable {
    let session: AVCaptureSession
}

/// The camera as the capture screen needs it. iOS does it on an iPhone; a
/// scripted one does where there is no camera, and in tests.
protocol CameraService: AnyObject {
    var preview: CameraPreview? { get }
    /// Asks for the camera the first time, then starts it.
    func start() async throws -> CameraStatus
    func stop() async
    /// The other lens.
    func flip() async throws -> CameraStatus
    func take(flash: CameraFlash) async throws -> CameraShot
    /// Goes closer or further away within `CameraStatus.zoomRange`, at once
    /// under a pinch or gliding after a tap.
    func zoom(to zoom: CGFloat, isGliding: Bool) async
    /// Sharp and bright at this point of the lens, from 0 to 1 each way, until
    /// something else is in front of it.
    func focus(at point: CGPoint) async
    /// Called when a running camera stopped by itself and didn't come back.
    var onBreak: (() -> Void)? { get set }
}

/// Which camera a launch uses.
enum CameraChoice {
    case live
    /// Hands back pictures that ship with the app.
    case scripted

    /// The iPhone's camera, or the pretend one in the simulator, which has
    /// none. An iPhone never gets the pretend one for lack of a camera: its
    /// pictures would pass for the user's own.
    static var whatIsThere: CameraChoice {
        #if targetEnvironment(simulator)
        .scripted
        #else
        .live
        #endif
    }

    func make() -> any CameraService {
        switch self {
        case .live: LiveCamera()
        case .scripted: ScriptedCamera()
        }
    }
}

/// A camera that takes the sample journal's pictures, one after the other.
/// Nothing it does touches a real camera or asks the system anything.
final class ScriptedCamera: CameraService {
    private let files: [URL]
    private var index = 0
    private var lens = Moment.Lens.back
    private var stills: [URL: UIImage] = [:]
    private var zoom: CGFloat = 1
    private(set) var preview: CameraPreview?
    var onBreak: (() -> Void)?

    /// - Parameter first: The picture it starts with, such as "cappuccino".
    init(bundle: Bundle = .main, first: String? = ScriptedCamera.asked) {
        let all = (bundle.urls(forResourcesWithExtension: "jpg", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(Moment.samplePrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let start = all.firstIndex { $0.lastPathComponent == "\(Moment.samplePrefix)\(first ?? "cappuccino").jpg" } ?? 0
        files = Array(all[start...] + all[..<start])
    }

    private static var asked: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "capturePhoto")
        #else
        nil
        #endif
    }

    private var file: URL? { files.isEmpty ? nil : files[index % files.count] }

    func start() async throws -> CameraStatus {
        #if DEBUG
        // `-captureCamera refused` or `unavailable`: what there is to see without one.
        switch UserDefaults.standard.string(forKey: "captureCamera") {
        case "refused": throw CameraProblem.refused
        case "unavailable": throw CameraProblem.unavailable
        default: break
        }
        #endif
        await look()
        return status
    }

    func stop() async {}

    /// Puts the picture whose turn it is in the viewfinder, read off the main thread.
    private func look() async {
        guard let file else {
            preview = .still(Self.blank)
            return
        }
        if stills[file] == nil { stills[file] = await Task.detached(priority: .userInitiated) { Self.decode(file) }.value ?? Self.blank }
        preview = .still(stills[file] ?? Self.blank)
    }

    func flip() async throws -> CameraStatus {
        lens = lens == .back ? .front : .back
        zoom = 1
        return status
    }

    func zoom(to zoom: CGFloat, isGliding: Bool) async { self.zoom = zoom }

    func focus(at point: CGPoint) async {}

    func take(flash: CameraFlash) async throws -> CameraShot {
        guard let file, let data = try? Data(contentsOf: file) else { throw CameraProblem.failed }
        let shot = CameraShot(data: data, lens: lens, takenAt: .now)
        // The next shot is another picture, as it would be.
        index += 1
        await look()
        return shot
    }

    private var status: CameraStatus {
        guard lens == .back else { return CameraStatus(lens: lens, canFlip: true, zoom: zoom, zoomRange: 1...4) }
        return CameraStatus(lens: lens, hasFlash: true, canFlip: true, zoom: zoom, zoomRange: 0.5...6, zoomSteps: [0.5, 1, 2])
    }

    private nonisolated static func decode(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_600,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    private static let blank = UIGraphicsImageRenderer(size: CGSize(width: 3, height: 4)).image { context in
        UIColor.darkGray.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 4))
    }
}

/// The iPhone's camera. Everything that touches the session happens on
/// `CaptureService`'s own queue; this only remembers what the screen shows.
final class LiveCamera: CameraService {
    private let service = CaptureService()
    private(set) var preview: CameraPreview?
    var onBreak: (() -> Void)?

    func start() async throws -> CameraStatus {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraProblem.refused }
        default: throw CameraProblem.refused
        }
        let status = try await service.start { [weak self] in
            Task { @MainActor in self?.onBreak?() }
        }
        preview = .live(service.feed)
        return status
    }

    func stop() async { await service.stop() }
    func flip() async throws -> CameraStatus { try await service.flip() }
    func take(flash: CameraFlash) async throws -> CameraShot { try await service.take(flash: flash) }
    func zoom(to zoom: CGFloat, isGliding: Bool) async { await service.zoom(to: zoom, isGliding: isGliding) }
    func focus(at point: CGPoint) async { await service.focus(at: point) }
}

nonisolated extension CGFloat {
    func limited(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

/// Owns the `AVCaptureSession`, in the way of Apple's AVCam sample: an actor
/// on a serial queue of its own, so starting the camera never holds up the screen.
actor CaptureService {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var isConfigured = false
    /// What the device calls the normal lens. On a camera with a wide lens as
    /// well, 1 is that one and the normal lens starts at 2.
    private var normal: CGFloat = 1
    /// Whether the camera screen wants a picture.
    private var isWanted = false
    private var restartedAt: ContinuousClock.Instant?
    private var onBreak: (@Sendable () -> Void)?
    private var watchers: [any NSObjectProtocol] = []
    /// Kept until each photo is done: the output doesn't hold on to them.
    private var inFlight: [Int64: PhotoReceiver] = [:]

    private let queue = DispatchSerialQueue(label: "dev.daijin.camera")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated let feed: CameraFeed

    init() {
        feed = CameraFeed(session: session)
    }

    /// - Parameter onBreak: The camera stopped by itself and didn't come back.
    func start(onBreak: @escaping @Sendable () -> Void) throws -> CameraStatus {
        self.onBreak = onBreak
        let isOpening = !isWanted || !isConfigured
        isWanted = true
        if !isConfigured {
            try configure()
        }
        // Only now: taking up a format puts the zoom back. The last photo's zoom
        // isn't the next one's, but a photo taken again keeps it.
        if isOpening { showNormalLens() }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw CameraProblem.unavailable }
        return status
    }

    /// iOS ended the session, such as when its media service started over. One
    /// that ends again right away is broken.
    private func restart() {
        guard isWanted else { return }
        let now = ContinuousClock.now
        let isAgain = restartedAt.map { now - $0 < .seconds(5) } ?? false
        restartedAt = now
        if !isAgain, !session.isRunning { session.startRunning() }
        if isAgain || !session.isRunning { onBreak?() }
    }

    func stop() {
        isWanted = false
        if session.isRunning { session.stopRunning() }
    }

    func flip() throws -> CameraStatus {
        guard let current = input else { throw CameraProblem.unavailable }
        let wanted: AVCaptureDevice.Position = current.device.position == .back ? .front : .back
        guard let device = Self.device(at: wanted), let replacement = try? AVCaptureDeviceInput(device: device) else { return status }
        session.beginConfiguration()
        session.removeInput(current)
        if session.canAddInput(replacement) {
            session.addInput(replacement)
            use(replacement)
        } else {
            session.addInput(current)
        }
        session.commitConfiguration()
        showNormalLens()
        return status
    }

    // MARK: - Zoom and focus

    func zoom(to zoom: CGFloat, isGliding: Bool) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let factor = zoom.limited(to: zoomRange(of: device)) * normal
        if isGliding {
            device.ramp(toVideoZoomFactor: factor, withRate: 8)
        } else {
            if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
            device.videoZoomFactor = factor
        }
    }

    func focus(at point: CGPoint) {
        aim(at: point, focus: .autoFocus, exposure: .autoExpose, isHeld: true)
    }

    /// Something else is in front of the camera: it looks after itself again.
    private func focusByItself() {
        aim(at: CGPoint(x: 0.5, y: 0.5), focus: .continuousAutoFocus, exposure: .continuousAutoExposure, isHeld: false)
    }

    private func aim(at point: CGPoint, focus: AVCaptureDevice.FocusMode, exposure: AVCaptureDevice.ExposureMode, isHeld: Bool) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(focus) {
            device.focusPointOfInterest = point
            device.focusMode = focus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(exposure) {
            device.exposurePointOfInterest = point
            device.exposureMode = exposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = isHeld
    }

    private func showNormalLens() {
        guard let device = input?.device else { return }
        normal = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1
        zoom(to: 1, isGliding: false)
        focusByItself()
    }

    private func zoomRange(of device: AVCaptureDevice) -> ClosedRange<CGFloat> {
        let least = device.minAvailableVideoZoomFactor / normal
        return least...max(least, min(device.maxAvailableVideoZoomFactor / normal, 6))
    }

    func take(flash: CameraFlash) async throws -> CameraShot {
        guard session.isRunning, let input else { throw CameraProblem.unavailable }
        // HEIC where the iPhone can make it.
        let settings = output.availablePhotoCodecTypes.contains(.hevc)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            : AVCapturePhotoSettings()
        let mode: AVCaptureDevice.FlashMode = switch flash {
        case .off: .off
        case .auto: .auto
        case .on: .on
        }
        if input.device.isFlashAvailable, output.supportedFlashModes.contains(mode) { settings.flashMode = mode }
        settings.photoQualityPrioritization = output.maxPhotoQualityPrioritization.rawValue >= AVCapturePhotoOutput.QualityPrioritization.balanced.rawValue ? .balanced : .speed
        // Upright however the iPhone is held.
        if let connection = output.connection(with: .video), let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
           connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let lens: Moment.Lens = input.device.position == .front ? .front : .back
        let id = settings.uniqueID
        let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            let receiver = PhotoReceiver(continuation)
            inFlight[id] = receiver
            output.capturePhoto(with: settings, delegate: receiver)
        }
        inFlight[id] = nil
        return CameraShot(data: data, lens: lens, takenAt: .now)
    }

    // MARK: - Setting up

    private func configure() throws {
        guard let device = Self.device(at: .back) ?? Self.device(at: .front), let first = try? AVCaptureDeviceInput(device: device) else {
            throw CameraProblem.unavailable
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(first), session.canAddOutput(output) else { throw CameraProblem.unavailable }
        session.addInput(first)
        session.addOutput(output)
        use(first)
        watch()
        isConfigured = true
    }

    private func watch() {
        guard watchers.isEmpty else { return }
        let center = NotificationCenter.default
        watchers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
                Task { await self?.restart() }
            },
            center.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
                Task { await self?.focusByItself() }
            },
        ]
    }

    /// What depends on the lens: how fast and how good the output may be, and
    /// which way is up.
    private func use(_ input: AVCaptureDeviceInput) {
        self.input = input
        output.maxPhotoQualityPrioritization = .quality
        // The moment the button was pressed, not the one after it.
        if output.isZeroShutterLagSupported { output.isZeroShutterLagEnabled = true }
        if output.isResponsiveCaptureSupported {
            output.isResponsiveCaptureEnabled = true
            if output.isFastCapturePrioritizationSupported { output.isFastCapturePrioritizationEnabled = true }
        }
        rotation = AVCaptureDevice.RotationCoordinator(device: input.device, previewLayer: nil)
    }

    private var status: CameraStatus {
        var status = CameraStatus(
            lens: input?.device.position == .front ? .front : .back,
            hasFlash: input?.device.isFlashAvailable ?? false,
            canFlip: Self.device(at: .back) != nil && Self.device(at: .front) != nil
        )
        guard let device = input?.device else { return status }
        status.zoom = device.videoZoomFactor / normal
        status.zoomRange = zoomRange(of: device)
        if status.lens == .back { status.zoomSteps = [0.5, 1, 2].filter(status.zoomRange.contains) }
        return status
    }

    /// The back camera that switches lenses by itself for something close, such
    /// as a plate, where the iPhone has one.
    private static func device(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .back, let wide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) { return wide }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }
}

/// Hears from the photo output, once, and passes the file on.
private nonisolated final class PhotoReceiver: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Data, any Error>?
    private var data: Data?

    init(_ continuation: CheckedContinuation<Data, any Error>) {
        self.continuation = continuation
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if error == nil { data = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        if let data, error == nil {
            continuation?.resume(returning: data)
        } else {
            continuation?.resume(throwing: CameraProblem.failed)
        }
        continuation = nil
    }
}
