import Synchronization

/// Something made when it is first asked for, and then kept.
///
/// The sample's files are opened this way: most people look at the sample once
/// or never, and nobody should wait for it when Daijin starts.
final class OnFirstUse<Value: Sendable>: Sendable {
    private let made = Mutex<Value?>(nil)
    private let make: @Sendable () -> Value

    init(_ make: @escaping @Sendable () -> Value) { self.make = make }

    var value: Value {
        made.withLock { made in
            if let value = made { return value }
            let value = make()
            made = value
            return value
        }
    }

    /// The sample can be made again at any time, so a file of it that can't be
    /// opened is no reason to keep anybody from the app: it runs in memory then.
    static func sample(file: @escaping @Sendable () throws -> Value, memory: @escaping @Sendable () throws -> Value) -> OnFirstUse {
        OnFirstUse {
            if let value = try? file() { return value }
            do { return try memory() } catch { fatalError("SQLite can't open a store in memory: \(error)") }
        }
    }
}
