import Foundation
import Testing
@testable import FinanzVaultKit

@Test func vaultRoundTrip() throws {
    let secret = Data("Miete Wohnung 12".utf8)
    let vault = try Vault(newPassword: "Schlüssel-Bund")
    let file = try vault.seal(secret)
    #expect(file.range(of: secret) == nil)
    #expect(try vault.seal(secret) != file)
    #expect(try Vault.open(file, password: "Schlüssel-Bund").content == secret)
    // u + combining diaeresis is the same password
    #expect(try Vault.open(file, password: "Schlu\u{308}ssel-Bund").content == secret)
    #expect(throws: VaultError.wrongPassword) { try Vault.open(file, password: "schlüssel-bund") }
    // Reopened files save with the same password.
    let again = try Vault.open(file, password: "Schlüssel-Bund").vault.seal(Data("neu".utf8))
    #expect(try Vault.open(again, password: "Schlüssel-Bund").content == Data("neu".utf8))
}

@Test func vaultRejectsChangedAndForeignFiles() throws {
    var file = try Vault(newPassword: "0123456789").seal(Data(repeating: 7, count: 500))
    file[file.count / 2] ^= 1
    #expect(throws: VaultError.self) { try Vault.open(file, password: "0123456789") }
    #expect(throws: VaultError.damaged) { try Vault.open(Data("SQLite format 3".utf8), password: "0123456789") }
    #expect(throws: VaultError.weakPassword) { try Vault(newPassword: "kurz") }
}
