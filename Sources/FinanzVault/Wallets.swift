import FinanzVaultKit
import Foundation
import SwiftData

extension Account {
    /// PayPal also when somebody made it as another kind of account.
    var isWallet: Bool { kind == AccountKind.wallet.rawValue || bankProvider?.id == "paypal" && kind != AccountKind.card.rawValue }
}

extension Account {
    /// Points, not money: no bookings, in no sum.
    var isPoints: Bool { kind == AccountKind.payback.rawValue }
    /// "12.345 PAYBACK-Punkte, Stand 26.12.2026"
    @MainActor var pointsText: String? { points.map { loc("\($0.formatted(.number.locale(german))) PAYBACK-Punkte") + (pointsDay.map { loc(", Stand \(Day.text($0))") } ?? "") } }
}

extension Booking {
    /// The money from the giro account or a card for a payment with PayPal, made by FinanzVault.
    var isFunding: Bool { WalletFunding.payment(in: importKey) != nil }
}

extension AppModel {
    /// Gives every payment the credit did not cover its other side. Runs with every save and changes nothing the second time.
    @discardableResult
    func settleWallets() -> Bool {
        let wallets = fetch(Account.self).filter(\.isWallet)
        // Only these few: reading all bookings with every save would be slow.
        let fundings = (try? context.fetch(FetchDescriptor<Booking>(predicate: #Predicate { $0.importKey.starts(with: "ausgleich|") }))) ?? []
        guard !wallets.isEmpty || !fundings.isEmpty else { return false }
        var known: [UUID: Booking] = [:], changed = false
        func drop(_ booking: Booking) { selection.remove(booking.uid); context.delete(booking); changed = true }
        for booking in fundings {
            guard let payment = WalletFunding.payment(in: booking.importKey) else { continue }
            if known[payment] == nil { known[payment] = booking } else { drop(booking) }
        }
        for wallet in wallets {
            let id = wallet.uid
            let own = ((try? context.fetch(FetchDescriptor<Booking>(predicate: #Predicate { $0.accountID == id }))) ?? []).filter { !$0.isFunding }
            let outside = WalletFunding.outside(own.map { .init(id: $0.uid, date: $0.date, cents: $0.cents) }, opening: wallet.openingCents)
            for payment in own where outside.contains(payment.uid) {
                if let old = known.removeValue(forKey: payment.uid) {
                    if old.cents != -payment.cents || old.date != payment.date || old.accountID != wallet.uid {
                        (old.cents, old.date, old.accountID) = (-payment.cents, payment.date, wallet.uid)
                        changed = true
                    }
                    continue
                }
                let new = Booking(ImportedBooking(date: payment.date, payee: "Ausgleich für \(payment.title)", purpose: "Von Girokonto oder Karte bezahlt", cents: -payment.cents),
                                  account: wallet.uid, category: transferCategory().uid)
                (new.uid, new.importKey, new.isDone) = (WalletFunding.id(for: payment.uid), WalletFunding.key(for: payment.uid), true)
                context.insert(new)
                changed = true
            }
        }
        // The payment is gone, or the credit covers it now.
        known.values.forEach(drop)
        return changed
    }

    /// The debit of the bank for a payment with PayPal, and the money that arrived there.
    /// Only where the bank names the service, and only what is not marked yet.
    func fundingPairs() -> [TransferPair] {
        let wallets = fetch(Account.self).filter(\.isWallet)
        guard !wallets.isEmpty else { return [] }
        let ids = Set(wallets.map(\.uid)), transfers = Set(fetch(SpendCategory.self).filter(\.isTransfer).map(\.uid))
        let bookings = fetch(Booking.self)
        var open: Set<UUID> = [], pairs: [TransferPair] = []
        for wallet in wallets {
            let name = (wallet.bankProvider?.name ?? (wallet.bank.isEmpty ? wallet.name : wallet.bank)).lowercased()
            guard name.count > 2 else { continue }
            let into = bookings.filter { $0.accountID == wallet.uid && $0.isFunding }
            guard !into.isEmpty else { continue }
            let out = bookings.filter { b in b.cents < 0 && !ids.contains(b.accountID) && "\(b.payee) \(b.purpose)".lowercased().contains(name) }
            for b in out where !b.notTransfer && !(b.categoryID.map(transfers.contains) ?? false) { open.insert(b.uid) }
            pairs += TransferPair.find((into + out).map { .init(id: $0.uid, account: $0.accountID, date: $0.date, cents: $0.cents) })
        }
        // Debits marked before take part, so none of them is paired twice.
        return pairs.filter { open.contains($0.out.id) }
    }
}
