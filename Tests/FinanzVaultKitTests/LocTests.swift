import Testing
@testable import FinanzVaultKit

struct LocTests {
    @Test func textsAreLookedUp() {
        let table = ["Konten": "Accounts", "%@ von %@": "%@ of %@", "%@ %% bezahlt": "%@ %% paid", "Stand %@": "As of %@"]
        func say(_ text: Loc) -> String { text.string(table) }
        #expect(say("Konten") == "Accounts" && say("Unbekannt") == "Unbekannt")
        #expect(say("\(2) von \("drei %@")") == "2 of drei %@")
        #expect(say("\(50) % bezahlt") == "50 % paid" && say("\(50) % offen") == "50 % offen")
        #expect(say("100 %") == "100 %" && say("Stand \(2027)") == "As of 2027")
    }
}
