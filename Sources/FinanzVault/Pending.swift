import FinanzVaultKit
import SwiftData
import SwiftUI

/// A transaction that the bank has announced but not booked. It never counts
/// in balances, budgets, or reports. Every fetch replaces those of its account.
@Model
final class Pending {
    var uid: UUID = UUID()
    var accountID: UUID = UUID()
    var date: Date = Date.now
    var payee: String = ""
    var purpose: String = ""
    var cents: Int = 0
    /// When the bank said so.
    var fetched: Date = Date.now

    init(_ item: ImportedBooking, account: UUID, fetched: Date) {
        (accountID, date, payee, purpose, cents, self.fetched) = (account, item.date, item.payee, item.purpose, item.cents, fetched)
    }

    init(_ r: Archive.PendingRecord) {
        (uid, accountID, date, payee, purpose, cents, fetched) = (r.uid, r.accountID, r.date, r.payee, r.purpose, r.cents, r.fetched)
    }

    var title: String { payee.isEmpty ? (purpose.isEmpty ? loc("Vorgemerkter Umsatz") : purpose) : payee }
}

extension Archive {
    struct PendingRecord: Codable { var uid: UUID, accountID: UUID, date: Date, payee: String, purpose: String, cents: Int, fetched: Date }
}

extension Archive.PendingRecord {
    init(_ p: Pending) { self.init(uid: p.uid, accountID: p.accountID, date: p.date, payee: p.payee, purpose: p.purpose, cents: p.cents, fetched: p.fetched) }
}

extension AppModel {
    /// Puts what the bank says now in place of what it said before. The caller saves.
    func replacePending(of account: UUID, with list: [ImportedBooking]) {
        for old in fetch(Pending.self) where old.accountID == account { context.delete(old) }
        let now = Date.now
        for item in list { context.insert(Pending(item, account: account, fetched: now)) }
    }
}

/// One pending transaction, in the columns of the booking list but paler and hatched.
struct PendingLine: View {
    let item: Pending
    let account: Account?
    let columns: BookingColumns

    var body: some View {
        HStack(alignment: .top, spacing: columns.isTight ? Space.sm : Space.md) {
            Text(Day.text(item.date)).font(.app(columns.isTight ? .callout : .body)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: columns.day, alignment: columns.isTight ? .leading : .center)
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    PayeeLogo(item.payee, item.purpose, size: 20) { if let provider = account?.bankProvider { BankTile(provider: provider).help(account?.name ?? "") } }
                    Text(item.title).font(.app(.body).weight(.bold)).lineLimit(1)
                }
                let below = [account?.name ?? "", item.payee.isEmpty ? "" : item.purpose].filter { !$0.isEmpty }.joined(separator: " · ")
                if !below.isEmpty { Text(below).font(.app(columns.isTight ? .callout : .body)).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Amount.bare(item.cents)).font(.app(columns.isTight ? .title3 : .title2)).monospacedDigit().lineLimit(1)
                .frame(width: columns.isTight ? nil : columns.amount, alignment: .trailing)
            // The place of the box, so the amounts stand in one column.
            Image(systemName: "square.fill").font(.app(.body)).hidden()
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, Space.sm)
        // A little wider than the line, so the amount keeps its column and still has room.
        .background { Hatching().clipShape(.rect(cornerRadius: 8, style: .continuous)).padding(.trailing, -Space.sm) }
        .padding(.vertical, Space.xs)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Vorgemerkt, noch nicht gebucht")
    }
}

/// Slanted stripes: not final yet.
private struct Hatching: View {
    var body: some View {
        Canvas { context, size in
            var stripes = Path()
            for x in stride(from: -size.height, to: size.width, by: 12) {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.primary.opacity(0.03)))
            context.stroke(stripes, with: .color(.primary.opacity(0.08)), lineWidth: 4)
        }
        .accessibilityHidden(true)
    }
}
