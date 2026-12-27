import DaijinCore
import Foundation
import MetricKit
import Synchronization

/// Crashes and hangs as iOS reported them, a day later at most. Kept on this
/// iPhone for "Report a problem", and never sent from here.
///
/// Only numbers are taken from what iOS hands over. Its texts can quote what
/// the app was working on, so they are dropped unread.
nonisolated final class TroubleLog: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = TroubleLog()

    private let file: URL
    /// One writer at a time: iOS calls on a thread of its own.
    private let lock = Mutex(())
    private let onCrash = Mutex<(@Sendable () -> Void)?>(nil)

    private override init() {
        file = URL.applicationSupportDirectory.appending(path: "troubles.json", directoryHint: .notDirectory)
        super.init()
    }

    /// - Parameter onCrash: A crash was noted, on any thread.
    func listen(onCrash told: @escaping @Sendable () -> Void) {
        onCrash.withLock { $0 = told }
        MXMetricManager.shared.add(self)
    }

    var kept: [ProblemReport.Trouble] { lock.withLock { _ in read() } }

    func forget() { lock.withLock { _ in try? FileManager.default.removeItem(at: file) } }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let found = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).map { crash in
                ProblemReport.Trouble(
                    kind: .crash, day: payload.timeStampEnd, version: crash.applicationVersion,
                    signal: crash.signal?.intValue, exception: crash.exceptionType?.intValue
                )
            } + (payload.hangDiagnostics ?? []).map { hang in
                ProblemReport.Trouble(
                    kind: .hang, day: payload.timeStampEnd, version: hang.applicationVersion,
                    seconds: hang.hangDuration.converted(to: .seconds).value
                )
            }
        }
        guard !found.isEmpty else { return }
        lock.withLock { _ in
            guard let data = try? JSONEncoder().encode(ProblemReport.Trouble.kept(read() + found, now: .now)) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if found.contains(where: { $0.kind == .crash }) { onCrash.withLock { $0 }?() }
    }

    /// Daily figures about use. Daijin doesn't look at them.
    func didReceive(_ payloads: [MXMetricPayload]) {}

    private func read() -> [ProblemReport.Trouble] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([ProblemReport.Trouble].self, from: $0) } ?? []
    }
}

/// Which Daijin this is, on what.
enum AppVersion {
    static var number: String { value("CFBundleShortVersionString") }
    /// "0.1.0 (1)"
    static var full: String { "\(number) (\(value("CFBundleVersion")))" }

    /// "iPhone17,1"
    static var model: String {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "Simulator"
        #else
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }

    private static func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}

/// What files take on this iPhone.
enum FileSizes {
    /// Everything in a folder and below it. Zero for one that isn't there.
    @concurrent
    nonisolated static func total(of folder: URL) async -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        while let file = files.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
