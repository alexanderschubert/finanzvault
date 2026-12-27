import CryptoKit
import Foundation
import LocalAuthentication
import os

/// Unlocking with Touch ID, Face ID, or a PIN, for this device only.
///
/// Both use a private key inside the Secure Enclave, which never leaves the
/// chip. The file next to the database is therefore useless on another device.
/// - Touch ID: the chip itself demands a fingerprint before it uses the key.
///   Adding or removing a fingerprint makes the key unusable.
/// - PIN: every guess needs the chip and a slow derivation. The app removes
///   the PIN after five wrong tries. A PIN is still weaker than the password
///   against someone who controls this Mac and user account.
public struct QuickUnlock: Codable, Sendable {
    public static let minimumPIN = 6
    public static let maximumFailures = 5
    private static let rounds = 600_000

    private struct Touch: Codable { var key: Data, sender: Data, sealed: Data }
    private struct PIN: Codable { var key: Data, salt: Data, rounds: Int, sealed: Data, failures = 0 }

    private var touch: Touch?
    private var pin: PIN?

    public init() {}

    public var hasTouch: Bool { touch != nil }
    public var hasPIN: Bool { pin != nil }
    public var isEmpty: Bool { touch == nil && pin == nil }
    public var triesLeft: Int { max(0, Self.maximumFailures - (pin?.failures ?? 0)) }

    public static var isSupported: Bool { SecureEnclave.isAvailable }
    /// True with a sensor and at least one saved fingerprint.
    public static var touchIsAvailable: Bool {
        isSupported && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    // MARK: Touch ID

    public mutating func enableTouch(for vault: Vault) throws { try enableTouch(for: vault, biometry: true) }

    /// `biometry: false` is for tests, which have no finger.
    mutating func enableTouch(for vault: Vault, biometry: Bool) throws {
        #if targetEnvironment(simulator)
        // The simulator has no key that demands a face, see openWithTouch.
        let key = try Self.enclaveKey(.privateKeyUsage)
        #else
        let key = try Self.enclaveKey(biometry ? [.privateKeyUsage, .biometryCurrentSet] : .privateKeyUsage)
        #endif
        // Sealing needs only the public half, so no fingerprint yet.
        let sender = P256.KeyAgreement.PrivateKey()
        let secret = try sender.sharedSecretFromKeyAgreement(with: key.publicKey)
        touch = Touch(key: key.dataRepresentation, sender: sender.publicKey.x963Representation,
                      sealed: try vault.wrap(with: Self.outer(secret, salt: Data(), "touch")))
    }

    public mutating func removeTouch() { touch = nil }

    /// Shows the Touch ID prompt and blocks until it is answered. Call it off the main thread.
    /// `instead` names the button that leaves the prompt, such as "Passwort verwenden".
    public func openWithTouch(_ data: Data, reason: String, instead: String? = nil) throws -> (vault: Vault, content: Data) {
        guard let touch else { throw VaultError.unavailable }
        let context = LAContext()
        context.localizedReason = reason
        context.localizedCancelTitle = instead
        #if targetEnvironment(simulator)
        // Only here the app asks by itself, to try the flow. On a device the chip asks.
        let done = DispatchSemaphore(value: 0)
        let allowed = OSAllocatedUnfairLock(initialState: false)
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, _ in
            allowed.withLock { $0 = ok }
            done.signal()
        }
        done.wait()
        guard allowed.withLock({ $0 }) else { throw VaultError.unavailable }
        #endif
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: touch.key, authenticationContext: context)
        let secret = try key.sharedSecretFromKeyAgreement(with: .init(x963Representation: touch.sender))
        guard let opened = try Vault.open(data, wrapped: touch.sealed, with: Self.outer(secret, salt: Data(), "touch")) else {
            throw VaultError.unavailable
        }
        return opened
    }

    /// The person closed the prompt, so nothing went wrong. The chip and the system report it differently.
    public static func isCancel(_ error: any Error) -> Bool {
        let e = error as NSError
        if e.domain == LAError.errorDomain, [LAError.userCancel, .systemCancel, .appCancel, .userFallback].map(\.rawValue).contains(e.code) { return true }
        if e.domain == NSOSStatusErrorDomain, e.code == Int(errSecUserCanceled) { return true }
        return e.underlyingErrors.contains(where: isCancel)
    }

    // MARK: PIN

    public static func isGood(pin: String) -> Bool {
        let digits = pin.utf8.map { Int($0) - 48 }
        guard digits.count >= minimumPIN, digits.allSatisfy({ (0...9).contains($0) }) else { return false }
        // 111111, 123456, 987654
        let steps = Set(zip(digits, digits.dropFirst()).map { $1 - $0 })
        return !(steps.count == 1 && [-1, 0, 1].contains(steps.first!))
    }

    /// Slow on purpose. Call it off the main thread.
    public mutating func setPIN(_ code: String, for vault: Vault) throws {
        guard Self.isGood(pin: code) else { throw VaultError.weakPIN }
        let key = try Self.enclaveKey(.privateKeyUsage)
        let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let outer = try Self.outer(code, key, salt, Self.rounds)
        pin = PIN(key: key.dataRepresentation, salt: salt, rounds: Self.rounds, sealed: try vault.wrap(with: outer))
    }

    public mutating func takePIN(from other: QuickUnlock) { pin = other.pin }
    public mutating func removePIN() { pin = nil }

    /// Count a try before checking it, and save that, so quitting the app does not win extra tries.
    public mutating func countTry() { pin?.failures += 1 }
    public mutating func resetTries() { pin?.failures = 0 }

    /// Slow on purpose. Call it off the main thread.
    public func open(_ data: Data, pin code: String) throws -> (vault: Vault, content: Data) {
        guard let pin, (100_000...10_000_000).contains(pin.rounds) else { throw VaultError.unavailable }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: pin.key)
        guard let opened = try Vault.open(data, wrapped: pin.sealed, with: Self.outer(code, key, pin.salt, pin.rounds)) else {
            throw VaultError.wrongPIN
        }
        return opened
    }

    // MARK: Keys

    private static func enclaveKey(_ flags: SecAccessControlCreateFlags) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        guard isSupported, let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, nil)
        else { throw VaultError.unavailable }
        return try .init(accessControl: access)
    }

    /// The PIN becomes a key pair of its own, so each guess needs one operation in the chip.
    private static func outer(_ code: String, _ key: SecureEnclave.P256.KeyAgreement.PrivateKey, _ salt: Data, _ rounds: Int) throws -> SymmetricKey {
        let scalar = try Vault.derive(code, salt: salt, rounds: rounds).withUnsafeBytes { Data($0) }
        let mine = try P256.KeyAgreement.PrivateKey(rawRepresentation: scalar)
        return outer(try key.sharedSecretFromKeyAgreement(with: mine.publicKey), salt: salt, "pin")
    }

    private static func outer(_ secret: SharedSecret, salt: Data, _ use: String) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("FinanzVault \(use) 1".utf8), outputByteCount: 32)
    }
}
