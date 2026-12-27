import Foundation
import Network

/// Says when the iPhone has a connection, and each time it gets another one.
final class ConnectionWatch {
    private let monitor = NWPathMonitor()

    func begin(_ connected: @escaping @MainActor @Sendable () -> Void) {
        monitor.pathUpdateHandler = { @Sendable path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in connected() }
        }
        monitor.start(queue: DispatchQueue(label: "daijin.connection", qos: .utility))
    }
}
