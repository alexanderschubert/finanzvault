import Foundation
import LocalAuthentication
import Testing
@testable import FinanzVaultKit

@Test(arguments: [("204816", true), ("111111", false), ("123456", false), ("987654", false), ("12345", false), ("12a456", false), ("１２３９８７", false)])
func pinRules(_ pin: String, good: Bool) { #expect(QuickUnlock.isGood(pin: pin) == good) }

@Test(.enabled(if: QuickUnlock.isSupported)) func pinOpensOnlyItsOwnFile() throws {
    let vault = try Vault(newPassword: "0123456789"), content = Data("Kontostand".utf8)
    let file = try vault.seal(content)
    var quick = QuickUnlock()
    #expect(throws: VaultError.weakPIN) { try quick.setPIN("000000", for: vault) }
    try quick.setPIN("204816", for: vault)
    let stored = try PropertyListEncoder().encode(quick)
    let loaded = try PropertyListDecoder().decode(QuickUnlock.self, from: stored)
    let opened = try loaded.open(file, pin: "204816")
    #expect(opened.content == content)
    #expect(throws: VaultError.wrongPIN) { try loaded.open(file, pin: "204817") }
    // Saved after a PIN unlock, the password still works.
    #expect(try Vault.open(opened.vault.seal(content), password: "0123456789").content == content)
    // A new password means a new key: the old PIN is useless.
    let other = try Vault(newPassword: "9876543210").seal(content)
    #expect(throws: VaultError.wrongPIN) { try loaded.open(other, pin: "204816") }
}

@Test(.enabled(if: QuickUnlock.isSupported)) func touchKeyOpensFile() throws {
    let vault = try Vault(newPassword: "0123456789"), content = Data("x".utf8)
    var quick = QuickUnlock()
    try quick.enableTouch(for: vault, biometry: false)
    #expect(try quick.openWithTouch(vault.seal(content), reason: "Test").content == content)
    #expect(quick.hasTouch && !quick.hasPIN)
}

@Test func closingThePromptIsNoError() {
    func error(_ domain: String, _ code: Int, under: NSError? = nil) -> NSError { NSError(domain: domain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:]) }
    let closed = error(LAError.errorDomain, LAError.userCancel.rawValue)
    #expect(QuickUnlock.isCancel(closed) && QuickUnlock.isCancel(error("CryptoTokenKit", -3, under: closed)))
    #expect(QuickUnlock.isCancel(error(NSOSStatusErrorDomain, -128)))
    #expect(!QuickUnlock.isCancel(error(LAError.errorDomain, LAError.biometryLockout.rawValue)) && !QuickUnlock.isCancel(VaultError.unavailable))
}
