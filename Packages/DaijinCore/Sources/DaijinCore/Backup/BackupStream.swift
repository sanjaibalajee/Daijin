import CryptoKit
import Foundation

// A backup is its header, then pieces of up to a megabyte, each with its
// length in front. Opened and put together the pieces are a list of items:
// name, size and bytes, and an empty name at the end. Only one piece is ever in
// memory, however many photos there are.

/// Writes a backup from its beginning to its end.
struct BackupWriter {
    static let pieceSize = 1 << 20
    /// Set in a piece's length when no piece follows.
    static let lastMark: UInt32 = 1 << 31

    private let file: FileHandle
    private let seal: BackupSeal
    private var waiting = Data()
    private var turn: UInt64 = 0

    /// - Parameter file: Open for writing, and empty.
    init(to file: FileHandle, header: BackupHeader, key: SymmetricKey?) throws {
        self.file = file
        seal = BackupSeal(key: key, header: header)
        try file.write(contentsOf: header.data)
    }

    mutating func add(_ name: String, _ data: Data) throws {
        try begin(name, size: Int64(data.count))
        try append(data)
    }

    /// Copies a file in, piece by piece.
    mutating func add(_ name: String, contentsOf url: URL, size: Int64, copied: (Int) -> Void = { _ in }) throws {
        try begin(name, size: size)
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        var left = size
        while left > 0 {
            try Task.checkCancellation()
            let count = try autoreleasepool {
                guard let data = try source.read(upToCount: Int(min(left, Int64(Self.pieceSize)))), !data.isEmpty else { throw BackupError.notWritten }
                try append(data)
                return data.count
            }
            left -= Int64(count)
            copied(count)
        }
    }

    /// Without this the file counts as cut short.
    mutating func finish() throws {
        waiting.append(big: UInt16(0))
        while waiting.count > Self.pieceSize { try writePiece(Self.pieceSize, isLast: false) }
        try writePiece(waiting.count, isLast: true)
        try file.synchronize()
    }

    private mutating func begin(_ name: String, size: Int64) throws {
        let bytes = Data(name.utf8)
        var start = Data()
        start.append(big: UInt16(bytes.count))
        start.append(bytes)
        start.append(big: size)
        try append(start)
    }

    private mutating func append(_ data: Data) throws {
        waiting.append(data)
        // One byte more than a piece: the last one is then never empty by accident.
        while waiting.count > Self.pieceSize { try writePiece(Self.pieceSize, isLast: false) }
    }

    private mutating func writePiece(_ count: Int, isLast: Bool) throws {
        let closed = try seal.close(Data(waiting.prefix(count)), turn: turn, isLast: isLast)
        waiting = Data(waiting.dropFirst(count))
        turn += 1
        var length = Data()
        length.append(big: UInt32(count) | (isLast ? Self.lastMark : 0))
        try file.write(contentsOf: length)
        try file.write(contentsOf: closed)
    }
}

/// Reads one from its beginning to its end. Whatever is handed out was in a
/// piece that opened, and `next` is `nil` only when the whole file did.
struct BackupReader {
    struct Item {
        var name: String
        var size: Int64
    }

    private let file: FileHandle
    private let seal: BackupSeal
    private var waiting = Data()
    private var turn: UInt64 = 0
    private var isOver = false
    /// Of the item last handed out, still to be read.
    private var left: Int64 = 0
    private(set) var bytesRead: Int64

    init(_ file: FileHandle, header: BackupHeader, key: SymmetricKey?) throws {
        self.file = file
        seal = BackupSeal(key: key, header: header)
        bytesRead = Int64(BackupHeader.length)
        try file.seek(toOffset: UInt64(BackupHeader.length))
    }

    static func header(of file: FileHandle) throws -> BackupHeader {
        try file.seek(toOffset: 0)
        return try BackupHeader(file.read(upToCount: BackupHeader.length) ?? Data())
    }

    /// The next item. What is left of the one before is read over, and checked.
    mutating func next() throws -> Item? {
        try read { _ in }
        let length = try take(2).big(UInt16.self, at: 0)
        guard length > 0 else {
            guard isOver, waiting.isEmpty else { throw BackupError.damaged }
            return nil
        }
        guard length <= 512, let name = String(data: try take(Int(length)), encoding: .utf8) else { throw BackupError.damaged }
        left = try take(8).big(Int64.self, at: 0)
        guard left >= 0 else { throw BackupError.damaged }
        return Item(name: name, size: left)
    }

    /// Hands out the item's bytes, a piece at a time.
    mutating func read(_ use: (Data) throws -> Void) throws {
        while left > 0 {
            try Task.checkCancellation()
            if waiting.isEmpty { try fill() }
            let part = Data(waiting.prefix(Int(min(left, Int64(waiting.count)))))
            waiting = Data(waiting.dropFirst(part.count))
            left -= Int64(part.count)
            try use(part)
        }
    }

    /// The whole item, for the small ones.
    mutating func data(atMost limit: Int64) throws -> Data {
        guard left <= limit else { throw BackupError.damaged }
        var data = Data()
        try read { data.append($0) }
        return data
    }

    private mutating func take(_ count: Int) throws -> Data {
        while waiting.count < count { try fill() }
        defer { waiting = Data(waiting.dropFirst(count)) }
        return Data(waiting.prefix(count))
    }

    private mutating func fill() throws {
        guard !isOver else { throw BackupError.damaged }
        let mark = try bytes(4).big(UInt32.self, at: 0)
        let isLast = mark & BackupWriter.lastMark != 0, count = Int(mark & ~BackupWriter.lastMark)
        guard count <= BackupWriter.pieceSize else { throw BackupError.damaged }
        let seal = seal, turn = turn, closed = try bytes(count + seal.overhead)
        waiting.append(try autoreleasepool { try seal.open(closed, turn: turn, isLast: isLast) })
        self.turn += 1
        guard isLast else {
            // An empty piece in the middle was never written, and could go on forever.
            guard count > 0 else { throw BackupError.damaged }
            return
        }
        isOver = true
        // Nothing may follow the last piece.
        guard try file.read(upToCount: 1)?.isEmpty != false else { throw BackupError.damaged }
    }

    private mutating func bytes(_ count: Int) throws -> Data {
        guard let data = try file.read(upToCount: count), data.count == count else { throw BackupError.damaged }
        bytesRead += Int64(count)
        return data
    }
}
