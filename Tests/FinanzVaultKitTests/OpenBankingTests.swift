import Foundation
import Security
import Testing
@testable import FinanzVaultKit

struct OpenBankingTests {
    static let app = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    /// Never changes, so sharing it is safe.
    nonisolated(unsafe) static let secret = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as [CFString: Any] as CFDictionary, nil)!
    static let der = SecKeyCopyExternalRepresentation(secret, nil)! as Data
    static func pem(_ data: Data, _ name: String) -> String { "-----BEGIN \(name)-----\n\(data.base64EncodedString(options: .lineLength64Characters))\n-----END \(name)-----\n" }
    static func wrap(_ tag: UInt8, _ data: Data) -> Data { Data([tag, 0x82, UInt8(data.count >> 8), UInt8(data.count & 0xFF)]) + data }
    static func client(_ send: @escaping OpenBankingClient.Send) throws -> OpenBankingClient { OpenBankingClient(key: try OpenBankingKey(app: app, pem: pem(der, "RSA PRIVATE KEY")), send: send) }

    @Test func bothKindsOfKeysSign() throws {
        let oid = Data([0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00])
        let newer = Self.wrap(0x30, Data([0x02, 0x01, 0x00]) + oid + Self.wrap(0x04, Self.der))
        for text in [Self.pem(Self.der, "RSA PRIVATE KEY"), Self.pem(newer, "PRIVATE KEY")] {
            let parts = try OpenBankingKey(app: Self.app, pem: text).token(at: Date(timeIntervalSince1970: 1_000)).split(separator: ".").map(String.init)
            func data(_ part: String) -> Data { Data(base64Encoded: part.replacing("-", with: "+").replacing("_", with: "/") + String(repeating: "=", count: (4 - part.count % 4) % 4))! }
            #expect(String(decoding: data(parts[0]), as: UTF8.self) == "{\"alg\":\"RS256\",\"kid\":\"\(Self.app)\",\"typ\":\"JWT\"}")
            #expect(SecKeyVerifySignature(SecKeyCopyPublicKey(Self.secret)!, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData, data(parts[2]) as CFData, nil))
        }
        #expect(throws: OpenBankingProblem.key) { try OpenBankingKey(app: Self.app, pem: "kein Schlüssel") }
        #expect(throws: OpenBankingProblem.key) { try OpenBankingKey(app: "keine-id", pem: Self.pem(Self.der, "RSA PRIVATE KEY")) }
    }

    @Test func theWayBack() throws {
        let back = "https://localhost/finanzvault"
        func code(_ text: String) throws -> String? { try OpenBankingClient.code(in: URL(string: text)!, back: back, state: "s") }
        #expect(try code("\(back)?state=s&code=abc") == "abc" && code("https://bank.example/?state=s&code=abc") == nil && code("https://localhost/anders?code=abc") == nil)
        #expect(throws: OpenBankingProblem.denied("")) { try code("\(back)?state=x&code=abc") }
        #expect(throws: OpenBankingProblem.denied("Abbruch")) { try code("\(back)?error=access_denied&error_description=Abbruch") }
    }

    @Test func readsAllPages() async throws {
        @Sendable func entry(_ side: String, _ amount: String, _ currency: String = "EUR", _ status: String = "BOOK") -> String {
            "{\"status\":\"\(status)\",\"credit_debit_indicator\":\"\(side)\",\"transaction_amount\":{\"currency\":\"\(currency)\",\"amount\":\"\(amount)\"},\"booking_date\":\"2026-12-21\",\"value_date\":\"2026-12-22\",\"creditor\":{\"name\":\"Laden\"},\"debtor\":{\"name\":\"Erika\"},\"creditor_account\":{\"iban\":\"DE02120300000000202051\"},\"remittance_information\":[\"Teil 1\",\"Teil 2\"]}"
        }
        let client = try Self.client { request in
            let query = request.url!.query() ?? ""
            #expect(request.url!.host() == "api.enablebanking.com" && request.httpMethod == "GET" && query.contains("date_from=2026-10-01"))
            return (Data((query.contains("continuation_key=k2") ? "{\"transactions\":[\(entry("CRDT", "20.5"))],\"continuation_key\":null}"
                          : "{\"transactions\":[\(entry("DBIT", "1234.50")),\(entry("DBIT", "5.00", "USD")),\(entry("DBIT", "5.00", "EUR", "PDNG")),{}],\"continuation_key\":\"k2\"}").utf8), 200)
        }
        let result = try await client.bookings(of: "u1", from: Day.parse("01.10.2026")!)
        #expect(result.bookings.map(\.cents) == [-123_450, 2_050] && result.bookings.map(\.payee) == ["Laden", "Erika"] && result.bookings[0].purpose == "Teil 1 Teil 2")
        #expect(result.foreign == 1 && result.pending == 1 && result.unreadable == 1)
        #expect(result.bookings[0].details.account == "DE02120300000000202051" && result.bookings[0].details.value == Day.parse("22.12.2026"))
    }

    @Test func problemsAreTold() async throws {
        for (code, error, expected) in [(401, "EXPIRED_SESSION", OpenBankingProblem.expired), (429, "ASPSP_RATE_LIMIT_EXCEEDED", .tooOften), (400, "REDIRECT_URI_NOT_ALLOWED", .address)] {
            let client = try Self.client { _ in (Data("{\"error\":\"\(error)\",\"message\":\"x\"}".utf8), code) }
            await #expect(throws: expected) { try await client.balance(of: "u1") }
        }
    }
}
