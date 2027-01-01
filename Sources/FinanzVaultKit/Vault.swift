import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: LocalizedError, Equatable {
    case wrongPassword, damaged, weakPassword, crypto, wrongPIN, weakPIN, unavailable

    public var errorDescription: String? {
        switch self {
        case .wrongPassword: loc("Das Passwort stimmt nicht.")
        case .damaged: loc("Die Datenbank ist beschädigt oder keine FinanzVault-Datei.")
        case .weakPassword: loc("Das Passwort braucht mindestens \(Vault.minimumLength) Zeichen.")
        case .wrongPIN: loc("Die PIN stimmt nicht.")
        case .weakPIN: loc("Die PIN braucht mindestens \(QuickUnlock.minimumPIN) Ziffern und darf nicht zu einfach sein.")
        case .unavailable: loc("Das geht auf diesem Gerät nicht.")
        case .crypto: loc("Die Verschlüsselung ist fehlgeschlagen.")
        }
    }
}

/// An open, password-protected file.
///
/// A random key encrypts the content (AES-256-GCM, a fresh nonce per save).
/// That key is itself encrypted with a key derived from the password
/// (PBKDF2-HMAC-SHA256). The password is never stored, so it cannot be recovered.
public struct Vault: Sendable {
    public static let minimumLength = 10
    private static let rounds = 600_000

    private struct File: Codable {
        var format = 1
        var rounds: Int
        var salt: Data
        var wrappedKey: Data
        var content: Data
    }

    private let key: SymmetricKey
    private let rounds: Int
    private let salt: Data
    private let wrappedKey: Data

    /// Slow on purpose (password derivation). Call it off the main thread.
    public init(newPassword: String) throws {
        guard newPassword.count >= Self.minimumLength else { throw VaultError.weakPassword }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw VaultError.crypto }
        salt = Data(bytes)
        rounds = Self.rounds
        key = SymmetricKey(size: .bits256)
        let outer = try Self.derive(newPassword, salt: salt, rounds: rounds)
        let raw = key.withUnsafeBytes { Data($0) }
        guard let box = try AES.GCM.seal(raw, using: outer, authenticating: Self.header(rounds, salt)).combined else {
            throw VaultError.crypto
        }
        wrappedKey = box
    }

    /// Opens a file. Slow on purpose, like `init(newPassword:)`.
    public static func open(_ data: Data, password: String) throws -> (vault: Vault, content: Data) {
        guard let file = try? PropertyListDecoder().decode(File.self, from: data), file.format == 1,
              (100_000...10_000_000).contains(file.rounds), file.salt.count == 32 else { throw VaultError.damaged }
        let outer = try derive(password, salt: file.salt, rounds: file.rounds)
        guard let box = try? AES.GCM.SealedBox(combined: file.wrappedKey) else { throw VaultError.damaged }
        guard let raw = try? AES.GCM.open(box, using: outer, authenticating: header(file.rounds, file.salt)) else {
            throw VaultError.wrongPassword
        }
        let key = SymmetricKey(data: raw)
        guard let sealed = try? AES.GCM.SealedBox(combined: file.content),
              let content = try? AES.GCM.open(sealed, using: key, authenticating: file.wrappedKey) else { throw VaultError.damaged }
        return (Vault(key: key, rounds: file.rounds, salt: file.salt, wrappedKey: file.wrappedKey), content)
    }

    /// The complete encrypted file for `content`.
    public func seal(_ content: Data) throws -> Data {
        guard let box = try AES.GCM.seal(content, using: key, authenticating: wrappedKey).combined else { throw VaultError.crypto }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(File(rounds: rounds, salt: salt, wrappedKey: wrappedKey, content: box))
    }

    /// The content of another file with the same key, such as the copy other
    /// devices write. Nil when it has another password.
    public func openSibling(_ data: Data) throws -> Data? {
        guard let file = try? PropertyListDecoder().decode(File.self, from: data), file.format == 1,
              let sealed = try? AES.GCM.SealedBox(combined: file.content) else { throw VaultError.damaged }
        guard file.wrappedKey == wrappedKey else { return nil }
        guard let content = try? AES.GCM.open(sealed, using: key, authenticating: wrappedKey) else { throw VaultError.damaged }
        return content
    }

    /// The content key, encrypted for another way to unlock this same file.
    func wrap(with outer: SymmetricKey) throws -> Data {
        let raw = key.withUnsafeBytes { Data($0) }
        guard let box = try AES.GCM.seal(raw, using: outer, authenticating: wrappedKey).combined else { throw VaultError.crypto }
        return box
    }

    /// Opens a file with a key from `wrap(with:)`. Nil when the key does not fit.
    static func open(_ data: Data, wrapped: Data, with outer: SymmetricKey) throws -> (vault: Vault, content: Data)? {
        guard let file = try? PropertyListDecoder().decode(File.self, from: data), file.format == 1,
              let sealed = try? AES.GCM.SealedBox(combined: file.content) else { throw VaultError.damaged }
        guard let box = try? AES.GCM.SealedBox(combined: wrapped),
              let raw = try? AES.GCM.open(box, using: outer, authenticating: file.wrappedKey) else { return nil }
        let key = SymmetricKey(data: raw)
        guard let content = try? AES.GCM.open(sealed, using: key, authenticating: file.wrappedKey) else { throw VaultError.damaged }
        return (Vault(key: key, rounds: file.rounds, salt: file.salt, wrappedKey: file.wrappedKey), content)
    }

    private init(key: SymmetricKey, rounds: Int, salt: Data, wrappedKey: Data) {
        self.key = key; self.rounds = rounds; self.salt = salt; self.wrappedKey = wrappedKey
    }

    private static func header(_ rounds: Int, _ salt: Data) -> Data { Data("FinanzVault 1 \(rounds) ".utf8) + salt }

    static func derive(_ password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        // The same umlaut can be typed as one or two code points.
        let secret = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = secret.withUnsafeBytes { secret in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret.bindMemory(to: CChar.self).baseAddress, secret.count,
                                 [UInt8](salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                 UInt32(rounds), &out, out.count)
        }
        guard status == kCCSuccess else { throw VaultError.crypto }
        return SymmetricKey(data: out)
    }
}
