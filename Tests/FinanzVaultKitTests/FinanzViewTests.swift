import Foundation
import Testing
@testable import FinanzVaultKit

/// Invented data in the format of FinanzView's DataExportController.
private let sample = """
{"metadata":{"application":"FinanzView","format":"finanzview-export","version":1},
"accounts":[
 {"id":1,"name":"Alltag","institution":"Musterbank","iban":"DE00 1234 5678 9012 3456 78","type":"checking","currency":"EUR","opening_balance":"100.00","include_in_total":true,"deleted_at":null},
 {"id":2,"name":"Karte","institution":null,"type":"other","currency":"EUR","opening_balance":0,"include_in_total":false,"deleted_at":null},
 {"id":3,"name":"Alt","type":"savings","currency":"EUR","opening_balance":"5.50","deleted_at":"2026-01-01T10:00:00.000000Z"},
 {"id":4,"name":"Dollar","type":"checking","currency":"USD","opening_balance":"1.00"}],
"categories":[
 {"id":11,"parent_id":10,"name":"Supermarkt","type":"expense","color":"#34c759","icon":"lucide:shopping-cart"},
 {"id":10,"parent_id":null,"name":"Lebensmittel","type":"expense"},
 {"id":12,"parent_id":null,"name":"Sonstiges","type":"expense"},
 {"id":13,"parent_id":null,"name":"Sonstiges","type":"income"}],
"category_rules":[
 {"id":1,"category_id":11,"pattern":"Frischmarkt","match_field":"any","is_active":true},
 {"id":2,"category_id":11,"pattern":"Aus","is_active":false},
 {"id":3,"category_id":11,"pattern":"Laden, GmbH","is_active":true}],
"tags":[],
"transactions":[
 {"id":1,"account_id":1,"category_id":11,"type":"expense","amount":"12.34","transaction_date":"2026-12-18T23:00:00.000000Z","description":"Einkauf","merchant":"FRISCHMARKT 0815","payee":"Frischmarkt","reference":"R1","notes":"Notiz","is_pending":false,"tags":[{"id":1,"name":"Urlaub, 2026"},{"id":2,"name":"Auto"}]},
 {"id":2,"account_id":1,"category_id":13,"type":"income","amount":"50.00","transaction_date":"2026-06-30T22:00:00.000000Z","description":"Erstattung","merchant":null,"is_pending":true,"transfer_dismissed":true,"tags":[]},
 {"id":3,"account_id":1,"transfer_account_id":2,"category_id":null,"type":"transfer","amount":"20.00","transaction_date":"2026-07-02","description":"Ausgleich","tags":[]},
 {"id":4,"account_id":1,"type":"expense","amount":"x","transaction_date":"2026-07-02","description":"Kaputt","tags":[]},
 {"id":5,"account_id":4,"type":"expense","amount":"3.00","transaction_date":"2026-07-02","description":"USD","tags":[]}],
"budgets":[
 {"id":1,"name":"Markt","amount":"400.00","period":"monthly","end_date":null,"is_active":true,"categories":[{"id":11}]},
 {"id":2,"name":"Essen","amount":"500.00","period":"monthly","end_date":null,"is_active":true,"categories":[{"id":10}]},
 {"id":4,"name":"Mischung","amount":"70.00","period":"monthly","end_date":null,"is_active":true,"categories":[{"id":10},{"id":12}]},
 {"id":3,"name":"Vorbei","amount":"9.00","period":"monthly","end_date":"2025-01-01","is_active":true,"categories":[{"id":12}]}],
"recurring_transactions":[
 {"id":1,"account_id":1,"category_id":11,"description":"Abo","amount":"9.99","type":"expense","frequency":"quarterly","next_date":"2026-12-31T23:00:00.000000Z","end_date":null,"is_active":true},
 {"id":2,"account_id":1,"description":"Aus","amount":"1.00","type":"expense","frequency":"monthly","next_date":"2026-12-31","is_active":false}],
"credit_cards":[{"id":1,"name":"Karte","card_account_id":2,"account_id":1,"credit_limit":"2000.00","billing_day":20,"payment_due_day":5,"statements":[]}],
"loans":[
 {"id":1,"name":"Autokredit","creditor_name":"Musterbank","principal_amount":"1200.00","paid_amount":"400.00","interest_rate":null,"installment_amount":"100.00","start_date":"2026-08-31T22:00:00.000000Z",
  "payments":[{"payment_type":"extra","status":"paid","amount":"0.00","paid_date":"2026-10-05"}]},
 {"id":2,"name":"Altkredit","principal_amount":"5000.00","paid_amount":"3000.00","interest_rate":"3.000","installment_amount":"100.00","start_date":"2026-01-01",
  "payments":[{"payment_type":"regular","status":"planned","due_date":"2027-01-01","amount":"100.00"}]},
 {"id":3,"name":"Fertig","principal_amount":"900.00","paid_amount":"900.00","installment_amount":"10.00","start_date":"2026-01-01","payments":[]}],
"plan_months":[
 {"month":"2026-11-01","groups":[{"name":"Alt","kind":"expense","items":[{"name":"Weg","amount":"1.00"}]}]},
 {"month":"2026-12-01","groups":[
  {"name":"Einkommen","kind":"income","items":[{"name":"Gehalt","amount":"2000.00","interval":"monthly"}]},
  {"name":"Fix","kind":"expense","items":[{"name":"Versicherung","amount":300.1,"interval":"yearly","due_day":15,"starts_on":"2026-03-01","ends_on":"2028-03-01"}]},
  {"name":"Kredite","kind":"loan","items":[{"name":"autokredit","amount":"100.00"},{"name":"Ratenkauf","amount":"25.00"}]}]}]}
"""

struct FinanzViewTests {
    private func read(_ text: String = sample) throws -> FinanzViewBackup {
        try FinanzViewBackup(Data(text.utf8), now: Day.parse("23.12.2026")!)
    }

    @Test func accountsAndBalances() throws {
        let b = try read()
        #expect(b.accounts.map(\.name) == ["Alltag", "Karte", "Alt"])
        #expect(b.accounts.map(\.kind) == ["giro", "card", "savings"])
        #expect(b.accounts.map(\.deleted) == [false, false, true])
        // 100 + 50 - 12.34 - 20, as FinanzView counts it.
        let balances = b.accounts.map { b.balance(of: $0) }
        #expect(balances == [11766, 2000, 550])
        #expect(b.notes.contains { $0.contains("Dollar") })
        #expect(b.notes.contains { $0.contains("Gesamtvermögen") && $0.contains("Karte") })
    }

    @Test func bookings() throws {
        let b = try read()
        #expect(b.bookings.count == 4)
        let first = b.bookings[0]
        #expect(Day.text(first.content.date) == "19.12.2026")
        #expect(first.content.cents == -1234)
        #expect(first.content.payee == "Frischmarkt")
        #expect(first.key == "19.12.2026|-1234|FRISCHMARKT 0815|Einkauf")
        #expect(first.content.note == "Notiz\nReferenz: R1")
        #expect(Tags.split(first.tags) == ["Urlaub  2026", "Auto"])
        #expect(Day.text(b.bookings[1].content.date) == "01.07.2026")
        #expect(b.bookings[1].pending && b.bookings[1].notTransfer)
        #expect(b.bookings[2...].map(\.content.cents) == [-2000, 2000])
        #expect(b.bookings.map(\.isTransfer) == [false, false, true, true])
        #expect(Set(b.bookings.map(\.id)).count == 4)
        #expect(b.notes.contains("Nicht lesbare Buchungen fehlen: 1"))
    }

    @Test func categoriesRulesBudgets() throws {
        let b = try read()
        #expect(b.categories.map(\.name) == ["Supermarkt", "Lebensmittel", "Sonstiges", "Sonstiges (Einnahmen)"])
        #expect(b.categories.map(\.parent) == [b.categories[1].id, nil, nil, nil])
        #expect(b.categories[0].keywords == ["Frischmarkt"])
        #expect(b.categories.map(\.budgetCents) == [40000, 50000, 0, 0])
        #expect(b.bookings[0].category == b.categories[0].id)
        #expect(b.bookings[1].category == b.categories[3].id)
        #expect(b.notes.contains { $0.hasPrefix("Budgets") && $0.hasSuffix(": Mischung") })
    }

    @Test func loansKeepTheKnownDebt() throws {
        let b = try read()
        let now = Day.parse("23.12.2026")!
        #expect(b.loans.map(\.name) == ["Autokredit", "Altkredit"])
        #expect(b.loans[0].terms.principal == 120000)
        #expect(Day.text(b.loans[0].terms.first) == "01.09.2026")
        #expect(b.loans[1].terms.principal == 200000)
        #expect(Day.text(b.loans[1].terms.first) == "01.01.2027")
        for (loan, left) in zip(b.loans, [80000, 200000]) {
            let schedule = try #require(loan.terms.schedule())
            #expect(loan.terms.remaining(on: now, in: schedule) == left)
        }
        #expect(b.notes.contains { $0.contains("Fertig") })
    }

    @Test func planTakesTheCurrentMonth() throws {
        let b = try read()
        #expect(b.posts.map(\.name) == ["Gehalt", "Versicherung", "Ratenkauf"])
        #expect(b.posts.map(\.cents) == [200000, 30010, 2500])
        #expect(b.posts.map(\.day) == [0, 15, 0])
        #expect(b.posts.map(\.every) == [1, 12, 1])
        #expect(b.posts.map(\.isIncome) == [true, false, false])
        #expect(b.posts[1].end == Day.parse("01.03.2028"))
    }

    @Test func cardDetails() throws {
        let b = try read()
        #expect(b.accounts[1].card == .init(limitCents: 200000, billingDay: 20, dueDay: 5, payFrom: b.accounts[0].id))
        #expect(b.accounts[0].card == nil && b.accounts.map(\.iban) == ["DE00123456789012345678", "", ""])
    }

    @Test func recurring() throws {
        let b = try read()
        #expect(b.recurring.map(\.name) == ["Abo"])
        #expect(b.recurring[0].cents == -999 && b.recurring[0].months == 3 && b.recurring[0].end == nil)
        #expect(Day.text(b.recurring[0].next) == "01.01.2027")
        #expect(b.recurring[0].category == b.categories[0].id && b.recurring[0].account == b.accounts[0].id)
        #expect(b.notes.contains { $0.hasPrefix("Wiederkehrende") && $0.hasSuffix(": Aus") })
    }

    @Test func sameIdsOnEveryRead() throws {
        let (a, b) = (try read(), try read())
        #expect(a.bookings.map(\.id) == b.bookings.map(\.id))
        #expect(a.posts.map(\.id) == b.posts.map(\.id))
    }

    @Test func otherFilesAreRefused() {
        #expect(throws: FinanzViewError.self) { try read("{\"a\":1}") }
        #expect(throws: FinanzViewError.self) { try read("kein json") }
        #expect(throws: FinanzViewError.self) { try read(sample.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")) }
    }
}
