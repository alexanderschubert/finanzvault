import FinanzVaultKit
import Foundation
import SwiftData

// The balance the bank told last counts. The opening balance of such an account is worked out
// backwards from it (`Ledger.opening`), so a missing or doubled booking never moves the balance,
// and what is booked on a later day still counts until the next fetch.

extension Account {
    /// Points and cash have no bank. PayPal tells its credit on its page.
    var takesBankBalance: Bool { !isPoints && kind != AccountKind.cash.rawValue }

    /// "Stand der Bank vom 28.12.2026, 10:14", nil when the balance is only added up here.
    @MainActor var bankText: String? {
        guard let day = bankDay, takesBankBalance else { return nil }
        let isWhole = Day.calendar.startOfDay(for: day) == day
        return (isWallet ? loc("Guthaben vom \(Day.text(day))") : loc("Stand der Bank vom \(Day.text(day))")) + (isWhole ? "" : ", \(day.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(german)))")
    }
}

extension Ledger {
    /// What the account had before its first booking.
    func opening(of account: Account) -> Int {
        guard let day = account.bankDay, account.takesBankBalance else { return account.openingCents }
        return account.bankCents - total(of: account.uid, until: day)
    }
}

extension AppModel {
    /// Takes the balance of the bank. The caller saves.
    func setBankBalance(_ cents: Int, of id: UUID, on day: Date = .now) {
        guard let account = fetch(Account.self).first(where: { $0.uid == id }), account.takesBankBalance else { return }
        (account.bankCents, account.bankDay) = (cents, day)
        fitOpening(account)
    }

    /// For versions before 4.5, which only know the opening balance.
    private func fitOpening(_ account: Account) {
        // PayPal: `settleWallets` starts from the opening balance to see what the credit covered. It has to stay.
        guard let day = account.bankDay, !account.isWallet else { return }
        let id = account.uid, limit = Day.calendar.date(byAdding: .day, value: 1, to: Day.calendar.startOfDay(for: day))!
        let own = (try? context.fetch(FetchDescriptor<Booking>(predicate: #Predicate { $0.accountID == id && $0.date < limit }))) ?? []
        account.openingCents = account.bankCents - own.reduce(0) { $0 + $1.cents }
    }

    /// The balance in a file, unless something newer is known. The bookings of the file are already here.
    func setBankBalance(_ closing: DayBalance, of id: UUID, newest: Date?) {
        guard let account = fetch(Account.self).first(where: { $0.uid == id }) else { return }
        if let known = account.bankDay, known >= closing.date { return }
        // Later bookings from elsewhere may have gaps before them, so an old file proves nothing about today.
        if let newest, Day.calendar.startOfDay(for: newest) > Day.calendar.startOfDay(for: closing.date) { return }
        setBankBalance(closing.cents, of: id, on: closing.date)
    }

    // MARK: Transfers

    /// Marks what is certainly a move between own accounts. Only bookings without a category,
    /// and never one where the person said no.
    @discardableResult
    func settleTransfers() -> Int {
        let accounts = fetch(Account.self).filter { !$0.isPoints }
        guard accounts.count > 1 else { return 0 }
        let bookings = fetch(Booking.self).filter { !$0.isFunding }
        guard bookings.contains(where: { $0.categoryID == nil && !$0.notTransfer }) else { return 0 }
        let wallets = Set(accounts.filter(\.isWallet).map(\.uid))
        let places = accounts.map(\.place)
        let items = bookings.filter { !wallets.contains($0.accountID) }.map { b in
            OwnTransfers.Item(id: b.uid, account: b.accountID, date: b.date, cents: b.cents, iban: b.otherAccount, text: "\(b.payee) \(b.purpose) \(b.bankKind)", isOpen: b.categoryID == nil && !b.notTransfer)
        }
        var found = OwnTransfers.find(items, places)
        // The debit for a bill, also when the card itself shows no payment.
        let open = Set(items.filter(\.isOpen).map(\.id)), ledger = Ledger(bookings.sorted { $0.date > $1.date }, fetch(SpendCategory.self))
        for card in accounts where card.kind == AccountKind.card.rawValue {
            for id in card.statements(ledger, count: 14).compactMap(\.debit) where open.contains(id) { found.insert(id) }
        }
        // PayPal: the bank names it, and the amount fits.
        for pair in fundingPairs() where open.contains(pair.out.id) { found.insert(pair.out.id) }
        guard !found.isEmpty else { return 0 }
        let category = transferCategory().uid
        for booking in bookings where found.contains(booking.uid) { booking.categoryID = category }
        return found.count
    }
}

extension Account {
    var place: OwnTransfers.Place {
        let isCard = kind == AccountKind.card.rawValue
        // A card and the account at the same bank share its name, so only a company with nothing but cards counts.
        let company = bankProvider?.id == "american-express" ? ["american express", "amex"] : []
        return .init(id: uid, iban: iban, isCard: isCard, words: isCard ? company + [name] : [], payFrom: payFrom)
    }
}
