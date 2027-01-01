import Foundation
import FinanzVaultKit
import SwiftData

/// Invented sample data: for snapshots (APP_SEED=1 with APP_STORE in /tmp)
/// and for "Mit Beispieldaten ansehen" on the empty overview.
enum SeedData {
    static func insertIfRequested(into model: AppModel) {
        guard ProcessInfo.processInfo.environment["APP_SEED"] == "1" else { return }
        guard Store.isOverridden else {
            print("APP_SEED ignored: APP_STORE must be a file in /tmp")
            return
        }
        insert(into: model)
    }

    static func insert(into model: AppModel, now: Date = .now) {
        guard model.fetch(Account.self).isEmpty else { return }
        let giro = Account(name: "Alltag", bank: "Musterbank", kind: .giro, openingCents: 184_250)
        let savings = Account(name: "Rücklagen", bank: "Musterbank", kind: .savings, openingCents: 620_000)
        let card = Account(name: "Kreditkarte", bank: "Beispielkarte", kind: .card, openingCents: 0)
        for (i, account) in [giro, savings, card].enumerated() {
            account.iban = ["DE00123456780000001234", "DE00876543210000005678", ""][i]
            // APP_PLAIN=1 shows no real banks, for pictures that get published.
            account.provider = ProcessInfo.processInfo.environment["APP_PLAIN"] == "1" ? "none" : ["dkb", "ing", "visa"][i]
            account.createdAt = now.addingTimeInterval(Double(i))
            model.context.insert(account)
        }

        let starters = model.fetch(SpendCategory.self)
        for (top, name, words) in [("Lebensmittel", "Supermarkt", "Supermarkt am Platz"), ("Lebensmittel", "Bäcker", "Bäckerei Kornblume"),
                                   ("Mobilität", "Tanken", "Tankstelle Süd"), ("Freizeit", "Essen gehen", "Restaurant Seeblick, Café Morgenrot")] {
            guard let above = starters.first(where: { $0.name == top }) else { continue }
            let new = SpendCategory(name: name, symbol: above.symbol, colorSlot: above.colorSlot, keywords: words)
            new.parentID = above.uid
            model.context.insert(new)
        }

        (card.limitCents, card.billingDay, card.dueDay, card.payFrom) = (250_000, 14, 28, giro.uid)

        // day of month, account, payee, purpose, cents
        let monthly: [(Int, Account, String, String, Int)] = [
            (1, giro, "Hausverwaltung Lindenhof", "Miete Wohnung 12", -89_000),
            (2, giro, "Stadtwerke Musterstadt", "Abschlag Strom", -6_800),
            (3, giro, "Funknetz Nord", "Mobilfunk Rechnung", -1_999),
            (4, giro, "Supermarkt am Platz", "Kartenzahlung", -6_432),
            (5, giro, "Eigenes Konto", "Umbuchung Rücklagen", -30_000),
            (5, savings, "Eigenes Konto", "Umbuchung Rücklagen", 30_000),
            (7, card, "Café Morgenrot", "Kartenzahlung", -1_240),
            (9, giro, "Verkehrsbetriebe", "Nahverkehr Monatskarte", -4_900),
            (11, giro, "Supermarkt am Platz", "Kartenzahlung", -8_115),
            (13, card, "Lichtspielhaus", "Kino 2 Karten", -2_600),
            (15, giro, "Muster Versicherung", "Haftpflicht Versicherung", -740),
            (17, giro, "Bäckerei Kornblume", "Kartenzahlung", -1_385),
            (18, card, "Restaurant Seeblick", "Kartenzahlung", -5_480),
            (19, giro, "Apotheke am Markt", "Kartenzahlung", -1_795),
            (20, card, "Buchhandlung Lesezeichen", "Bestellung 4711", -3_290),
            (21, giro, "Supermarkt am Platz", "Kartenzahlung", -9_260),
            (22, giro, "Tankstelle Süd", "Kartenzahlung", -5_870),
            (27, giro, "Beispiel GmbH", "Gehalt", 284_000),
        ]
        let factors = [100, 92, 111, 104, 88, 118, 97, 109, 95, 121, 90, 106]
        for back in 0..<12 {
            let month = Day.calendar.date(byAdding: .month, value: -back, to: Analysis.startOfMonth(now))!
            var lists: [UUID: [ImportedBooking]] = [:]
            for (day, account, payee, purpose, cents) in monthly {
                let date = Day.calendar.date(byAdding: .day, value: day - 1, to: month)!
                guard date <= now else { continue }
                // Everyday spending varies; contracts, salary, and transfers do not.
                let varies = purpose.hasPrefix("Kartenzahlung") || purpose.hasPrefix("Bestellung")
                let amount = varies ? cents * factors[(back + day) % 12] / 100 : cents
                lists[account.uid, default: []].append(.init(date: date, payee: payee, purpose: purpose, cents: amount,
                    details: .init(kind: cents > 0 ? "Gutschrift" : purpose.hasPrefix("Kartenzahlung") ? "Kartenzahlung" : "Überweisung", value: date, account: purpose.hasPrefix("Kartenzahlung") ? "" : "DE02120300000000202051", bic: purpose.hasPrefix("Kartenzahlung") ? "" : "BYLADEM1001")))
            }
            for (account, list) in lists { model.add(list, to: account) }
        }
        let year = Day.calendar.date(byAdding: .month, value: -10, to: Analysis.startOfMonth(now))!
        let posts: [(String, String, Bool, Int, Int, Int)] = [
            ("Gehalt", "Einnahmen", true, 284_000, 1, 27), ("Miete", "Wohnen", false, 89_000, 1, 1), ("Strom", "Wohnen", false, 6_800, 1, 2),
            ("Mobilfunk", "Verträge", false, 1_999, 1, 3), ("Haftpflicht", "Versicherungen", false, 740, 1, 15),
            ("Kfz-Versicherung", "Versicherungen", false, 14_250, 3, 28), ("Rundfunkbeitrag", "Verträge", false, 5_508, 3, 15),
            ("Sparrate", "Rücklagen", false, 30_000, 1, 5), ("Lebensmittel", "Alltag", false, 45_000, 1, 0), ("Fitness", "Verträge", false, 2_990, 1, 30),
        ]
        for (index, (name, group, income, cents, every, day)) in posts.enumerated() {
            let start = Day.calendar.date(byAdding: .month, value: every == 3 ? index % 3 : 0, to: year)!
            let post = PlanPost(name: name, group: group, isIncome: income, cents: cents, every: every, start: start, end: nil)
            post.dueDay = day
            if name == "Lebensmittel" { post.categoryID = starters.first { $0.name == name }?.uid }
            model.context.insert(post)
        }
        let shopping = model.fetch(SpendCategory.self)
        for (name, cents, months, days) in [("Videodienst", -1_299, 1, 4), ("Sportverein", -9_600, 6, 40), ("Wochenmarkt-Kiste", -2_450, 0, 6), ("Nebenjob", 42_000, 1, 9)] {
            let day = Day.calendar.date(byAdding: .day, value: days, to: now)!
            let category = shopping.first { $0.name == (cents > 0 ? "Einkommen" : months == 0 ? "Lebensmittel" : "Freizeit") }?.uid
            model.context.insert(Recurring(name: name, cents: cents, account: giro.uid, category: category, months: months, next: day))
        }
        let loan = Loan(name: "Autokredit", lender: "Musterbank", principalCents: 1_200_000, yearlyRate: 4.9, installmentCents: 28_500, first: year)
        model.context.insert(loan)
        model.context.insert(LoanExtra(loanID: loan.uid, date: Day.calendar.date(byAdding: .month, value: 4, to: year)!, cents: 100_000))
        model.context.insert(Loan(name: "Fahrrad", lender: "Radhaus", principalCents: 120_000, yearlyRate: 0, installmentCents: 10_000, first: year))
        for booking in model.fetch(Booking.self) where booking.payee == "Tankstelle Süd" { booking.tags = "Auto" }

        let recent = Day.calendar.date(byAdding: .day, value: -10, to: now)!
        for booking in model.fetch(Booking.self) where booking.date < recent { booking.isDone = true }
        model.save()
    }
}

extension SeedData {
    /// An invented FinanzView backup for the self-test and snapshots.
    static let finanzView = """
    {"metadata":{"format":"finanzview-export","version":1},
    "accounts":[{"id":1,"name":"FV Giro","institution":"Musterbank","type":"checking","currency":"EUR","opening_balance":"1000.00"},
     {"id":2,"name":"FV Karte","type":"credit_card","currency":"EUR","opening_balance":"0.00"},
     {"id":3,"name":"FV Alt","type":"savings","currency":"EUR","opening_balance":"0.00","deleted_at":"2026-01-01T10:00:00.000000Z"}],
    "categories":[{"id":1,"name":"Lebensmittel","type":"expense","color":"#34c759","icon":"lucide:shopping-cart"},
     {"id":3,"name":"Unterwegs","type":"expense","color":"#0a84ff","icon":"🍽️"},
     {"id":2,"parent_id":3,"name":"Bäcker","type":"expense","color":"#ff9500","icon":"🛒"}],
    "category_rules":[{"id":1,"category_id":1,"pattern":"Frischmarkt","is_active":true}],
    "transactions":[
     {"id":1,"account_id":1,"category_id":1,"type":"expense","amount":"50.00","transaction_date":"2026-12-01T23:00:00.000000Z","description":"Einkauf FV","merchant":"Frischmarkt","tags":[]},
     {"id":2,"account_id":1,"type":"income","amount":"100.00","transaction_date":"2026-12-02T23:00:00.000000Z","description":"Erstattung","tags":[]},
     {"id":3,"account_id":1,"transfer_account_id":2,"type":"transfer","amount":"20.00","transaction_date":"2026-12-03T23:00:00.000000Z","description":"FV Ausgleich","tags":[]},
     {"id":4,"account_id":3,"type":"expense","amount":"7.00","transaction_date":"2025-12-03T23:00:00.000000Z","description":"Alt","tags":[]}],
    "budgets":[{"id":1,"name":"Bäcker","amount":"30.00","period":"monthly","is_active":true,"categories":[{"id":2}]},
     {"id":2,"name":"Essen","amount":"300.00","period":"monthly","is_active":true,"categories":[{"id":1}]}],
    "recurring_transactions":[{"id":1,"account_id":1,"category_id":2,"description":"Streaming","amount":"9.99","type":"expense","frequency":"monthly","next_date":"2099-12-31T23:00:00.000000Z","is_active":true}],"credit_cards":[{"id":1,"card_account_id":2,"account_id":1,"credit_limit":"1500.00","billing_day":20,"payment_due_day":3}],
    "loans":[{"id":1,"name":"FV Kredit","principal_amount":"1000.00","paid_amount":"400.00","interest_rate":"2.000","installment_amount":"50.00","start_date":"2026-01-01","payments":[]}],
    "plan_months":[{"month":"2026-01-01","groups":[{"name":"Fix","kind":"expense","items":[{"name":"Vereinsbeitrag","amount":"12.00","interval":"monthly"}]}]}]}
    """
}

extension SeedData {
    /// Installments that were paid, for pictures and checks. One is missing.
    static func payLoan(_ model: AppModel) {
        guard let loan = model.fetch(Loan.self).first(where: { $0.name == "Autokredit" }), let account = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }),
              let schedule = loan.terms(model.fetch(LoanExtra.self)).schedule() else { return }
        let paid = schedule.filter { $0.date <= .now && $0.number > 2 && $0.number != 8 }
        model.add(paid.map { .init(date: $0.date.addingTimeInterval(86_400), payee: "Musterbank", purpose: "Autokredit Rate \($0.number)", cents: -$0.amount) }, to: account.uid)
    }

    /// Three purchases in payments: one with fees and a gap, one every two weeks, one paid off.
    static func buyInPayments(_ model: AppModel) {
        guard let account = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }) else { return }
        let today = Day.calendar.startOfDay(for: .now)
        func day(_ days: Int) -> Date { Day.calendar.date(byAdding: .day, value: days, to: today)! }
        func buy(_ name: String, _ provider: String, _ shop: String, _ price: Int, _ count: Int, _ step: Int, _ fee: Int?, _ first: Date, paid: (Int) -> Bool) {
            let loan = Loan(name: name, lender: provider, principalCents: price, yearlyRate: fee == nil ? 0 : 10.99, installmentCents: 0, first: first)
            (loan.isSmall, loan.count, loan.stepDays, loan.feeCents, loan.shop) = (true, count, step, fee, shop)
            (loan.boughtOn, loan.reference, loan.contact, loan.note) = (Day.calendar.date(byAdding: .day, value: -30, to: first), "B-2026-\(price)", "hilfe@example.com", "Rückgabe bis zwei Wochen nach dem Kauf möglich.")
            loan.accountID = account.uid
            model.context.insert(loan)
            let rows = (loan.terms([]).schedule() ?? []).filter { $0.date < today && paid($0.number) }
            model.add(rows.map { .init(date: $0.date.addingTimeInterval(86_400), payee: provider, purpose: "Rate \($0.number) \(loan.reference)", cents: -$0.amount) }, to: account.uid)
        }
        buy("Notebook", "PayPal", "Musterelektronik", 89_900, 12, 0, 5_346, day(-130)) { $0 != 3 }
        buy("Winterjacke", "Klarna", "Modehaus Beispiel", 14_990, 3, 14, nil, day(-16)) { _ in true }
        buy("Kopfhörer", "Amazon", "Amazon", 24_900, 5, 0, nil, day(-170)) { _ in true }
        model.save()
    }
}

extension SeedData {
    /// Contracts with and without a logo, only for pictures while working on the app.
    static func companies(_ model: AppModel) {
        for (name, provider, kind, cents) in [("Handyvertrag", "Telekom Deutschland GmbH", "phone", 3_995), ("Netflix", "", "subscription", 1_399), ("Musik", "Spotify AB", "subscription", 1_099), ("Internet", "1&1 Telecom", "phone", 3_499), ("Strom", "Stadtwerke Muster", "energy", 8_900), ("Girokonto", "Commerzbank", "other", 490)] {
            let new = Contract(name: name, cents: cents, months: 1)
            (new.provider, new.kind) = (provider, kind)
            model.context.insert(new)
        }
        if let giro = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }) {
            for (i, (payee, purpose, cents)) in [("Allianz Versicherungs-AG", "Hausrat 2027", -8_940), ("PayPal Europe S.a.r.l.", "PP.1234.PP . SPOTIFY, Ihr Einkauf bei SPOTIFY", -1_099), ("Vattenfall Europe Sales", "Abschlag Strom", -8_900), ("Telekom Deutschland GmbH", "Mobilfunk", -3_995),
                                                 ("auxmoney GmbH", "Rate", -12_500), ("ADAC e.V.", "Mitgliedsbeitrag", -5_400), ("Bäckerei Übung", "Kartenzahlung", -640), ("AMAZON EU SARL", "Bestellung", -2_399), ("E.ON Energie", "Gas", -6_100), ("RUNDFUNK ARD, ZDF, DRADIO", "Beitrag", -5_508)].enumerated() {
                model.context.insert(Booking(ImportedBooking(date: Day.calendar.startOfDay(for: .now).addingTimeInterval(Double(-i) * 3_600 * 20), payee: payee, purpose: purpose, cents: cents), account: giro.uid, category: nil))
            }
        }
        model.save()
    }
}
