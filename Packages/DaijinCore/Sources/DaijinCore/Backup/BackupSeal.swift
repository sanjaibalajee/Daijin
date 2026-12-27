import CommonCrypto
import CryptoKit
import Foundation

/// The first bytes of a backup. They are never secret: which version wrote it,
/// whether it has a password, and what the key is worked out with.
struct BackupHeader: Equatable {
    static let magic = Data("DAIJINBK".utf8)
    static let version: UInt16 = 1
    static let length = 8 + 2 + 1 + 4 + 32 + 32

    /// OWASP's advice for PBKDF2 with SHA-256. About a third of a second on an
    /// iPhone, once for each file, and for each guess of whoever finds it.
    static let rounds: UInt32 = 600_000
    /// A file can't ask for hours of work, or for none.
    static let allowedRounds: ClosedRange<UInt32> = 1_000...5_000_000

    var isSealed: Bool
    var rounds: UInt32
    /// Fresh for every file, so the same password never gives the same key twice.
    var salt: Data
    /// Tells a wrong password from a damaged file. Zeros without a password.
    var check = Data(count: 32)

    /// Everything the check itself is made over.
    private var start: Data {
        var data = Self.magic
        data.append(big: Self.version)
        data.append(isSealed ? 1 : 0)
        data.append(big: rounds)
        data.append(salt)
        return data
    }

    var data: Data { start + check }

    init(isSealed: Bool, rounds: UInt32) {
        self.isSealed = isSealed
        self.rounds = rounds
        salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    init(_ data: Data) throws {
        let data = Data(data)
        guard data.count >= Self.magic.count, data.prefix(Self.magic.count) == Self.magic else { throw BackupError.notABackup }
        guard data.count >= Self.magic.count + 2 else { throw BackupError.damaged }
        // Asked before anything else is read: a later version may look different from here on.
        let version = data.big(UInt16.self, at: 8)
        guard version <= Self.version else { throw BackupError.newerVersion }
        guard version > 0, data.count == Self.length, data[10] <= 1 else { throw BackupError.damaged }
        isSealed = data[10] == 1
        rounds = data.big(UInt32.self, at: 11)
        salt = data[15..<47]
        check = data[47..<79]
        guard !isSealed || Self.allowedRounds.contains(rounds) else { throw BackupError.damaged }
    }

    /// Takes a new password. Slow on purpose.
    mutating func lock(with password: String) throws -> SymmetricKey {
        let master = try Self.stretch(password, salt: salt, rounds: rounds)
        check = Data(HMAC<SHA256>.authenticationCode(for: start, using: Self.key("check", from: master)))
        return Self.key("contents", from: master)
    }

    /// The key to the pieces, if this is the password. As slow.
    func unlock(with password: String) throws -> SymmetricKey {
        let master = try Self.stretch(password, salt: salt, rounds: rounds)
        guard HMAC<SHA256>.isValidAuthenticationCode(check, authenticating: start, using: Self.key("check", from: master)) else {
            throw BackupError.wrongPassword
        }
        return Self.key("contents", from: master)
    }

    /// One password, a key for each use.
    private static func key(_ use: String, from master: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("daijin.backup.\(use)".utf8), outputByteCount: 32)
    }

    /// PBKDF2 with SHA-256.
    ///
    /// CryptoKit has HKDF, which is fast and meant for keys that are random
    /// already. A password isn't: whoever has the file can try millions, so
    /// each try has to cost something. PBKDF2 is the one slow function the
    /// system itself ships (in CommonCrypto). scrypt and Argon2 also cost a
    /// guesser memory, but would each bring in someone else's cryptography for
    /// a file that the user keeps to themselves.
    private static func stretch(_ password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        // One spelling for letters that can be typed in two ways, such as é.
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBufferPointer { password in
            password.withMemoryRebound(to: CChar.self) { password in
                salt.withUnsafeBytes { salt in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2), password.baseAddress, password.count,
                        salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw BackupError.wrongPassword }
        return SymmetricKey(data: key)
    }
}

/// Closes and opens the pieces a backup is made of. Every piece knows the file
/// it is in, its turn and whether it is the last, so one that was moved, left
/// out, changed or taken from another backup doesn't open.
struct BackupSeal {
    /// `nil` without a password. The pieces are then only fingerprinted, which
    /// finds damage but keeps no secret and no determined forger out.
    var key: SymmetricKey?
    private let file: Data

    /// AES-GCM's tag, or a SHA-256 fingerprint.
    var overhead: Int { key == nil ? 32 : 16 }

    init(key: SymmetricKey?, header: BackupHeader) {
        self.key = key
        file = Data(SHA256.hash(data: header.data))
    }

    func close(_ piece: Data, turn: UInt64, isLast: Bool) throws -> Data {
        let about = about(turn, isLast)
        guard let key else { return piece + fingerprint(piece, about) }
        let box = try AES.GCM.seal(piece, using: key, nonce: nonce(turn), authenticating: about)
        return box.ciphertext + box.tag
    }

    func open(_ closed: Data, turn: UInt64, isLast: Bool) throws -> Data {
        guard closed.count >= overhead else { throw BackupError.damaged }
        let about = about(turn, isLast), piece = Data(closed.dropLast(overhead)), tag = Data(closed.suffix(overhead))
        guard let key else {
            guard fingerprint(piece, about) == tag else { throw BackupError.damaged }
            return piece
        }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(nonce: nonce(turn), ciphertext: piece, tag: tag), using: key, authenticating: about)
        } catch {
            throw BackupError.damaged
        }
    }

    private func about(_ turn: UInt64, _ isLast: Bool) -> Data {
        var data = file
        data.append(big: turn)
        data.append(isLast ? 1 : 0)
        return data
    }

    private func fingerprint(_ piece: Data, _ about: Data) -> Data {
        var hash = SHA256()
        hash.update(data: about)
        hash.update(data: piece)
        return Data(hash.finalize())
    }

    /// Counted, never random: the key belongs to this one file, so a turn is never used twice with it.
    private func nonce(_ turn: UInt64) throws -> AES.GCM.Nonce {
        var data = Data(count: 4)
        data.append(big: turn)
        return try AES.GCM.Nonce(data: data)
    }
}

extension Data {
    mutating func append<Number: FixedWidthInteger>(big number: Number) {
        Swift.withUnsafeBytes(of: number.bigEndian) { append(contentsOf: $0) }
    }

    /// The caller knows that the bytes are there.
    func big<Number: FixedWidthInteger>(_ type: Number.Type, at offset: Int) -> Number {
        let start = index(startIndex, offsetBy: offset)
        return self[start..<index(start, offsetBy: MemoryLayout<Number>.size)].reduce(0) { $0 << 8 | Number($1) }
    }
}
