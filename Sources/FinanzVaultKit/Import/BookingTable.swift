import Foundation

/// Finds bookings in a table from another app or a bank. The names of the
/// columns tell which app wrote it.
enum BookingTable {
    static func read(_ rows: [[String]]) -> ImportFile? {
        for (index, row) in rows.prefix(30).enumerated() {
            if let columns = Columns(row) { return read(rows.dropFirst(index + 1), columns) }
        }
        return nil
    }

    private struct Group {
        var account: ImportedAccount
        var balances: [DayBalance] = []
    }

    private static func read(_ rows: ArraySlice<[String]>, _ c: Columns) -> ImportFile {
        func value(_ row: [String], _ index: Int?) -> String {
            guard let index, index < row.count else { return "" }
            return BankStatement.squeeze(row[index])
        }
        let monthFirst = DateOrder.monthFirst(rows.map { value($0, c.date) }, usual: c.isEnglish)
        let ids = Set(rows.map { value($0, c.id) }).subtracting([""])
        var groups: [String: Group] = [:], order: [String] = [], divided = 0
        for row in rows {
            let number = value(row, c.account), code = value(row, c.bankCode)
            let key = [code, number].joined(separator: "/")
            if groups[key] == nil {
                groups[key] = Group(account: ImportedAccount(number: number, bankCode: code, name: value(row, c.accountName)))
                order.append(key)
            }
            // The bank booked the whole, not its parts.
            let whole = value(row, c.parent)
            if !whole.isEmpty, whole != value(row, c.id), ids.contains(whole) { groups[key]!.account.result.parts += 1; continue }
            if c.isPending(value(row, c.status)) { groups[key]!.account.result.pending += 1; continue }
            guard ["", "EUR", "€", "EURO"].contains(value(row, c.currency).uppercased()) else { groups[key]!.account.result.foreign += 1; continue }
            let amount = value(row, c.amount)
            guard let date = DateOrder.day(value(row, c.date), monthFirst: monthFirst), var cents = c.isPlain ? BankStatement.cents(amount) : Money.parse(amount) else {
                groups[key]!.account.result.unreadable += 1; continue
            }
            switch value(row, c.sign).uppercased() {
            case "DBIT", "S", "SOLL", "D": cents = -abs(cents)
            case "": if c.isPlain { groups[key]!.account.result.unreadable += 1; continue }
            default: break
            }
            var payee = value(row, c.payee)
            // Some banks have one column for the payer and one for the payee.
            if cents > 0, !value(row, c.payer).isEmpty { payee = value(row, c.payer) }
            var purpose = ""
            for index in c.purpose {
                // StarMoney cuts the text after 27 characters.
                let line = value(row, index)
                purpose += line + (line.count < 27 ? " " : "")
            }
            let path = ImportCategory.path([value(row, c.category), value(row, c.subcategory)].filter { !$0.isEmpty }.flatMap { $0.split(whereSeparator: { c.levels.contains($0) }).map(String.init) })
            let moved = ["ja", "true", "yes", "wahr", "1", "x"].contains(value(row, c.transfer).lowercased())
            groups[key]!.account.result.bookings.append(.init(
                date: date, payee: payee, purpose: BankStatement.squeeze(purpose), cents: cents, category: path, note: value(row, c.note),
                tags: c.tags == nil ? "" : tags(value(row, c.tags)), isTransfer: moved || ImportCategory.isTransfer(path),
                details: .init(kind: value(row, c.kind), value: DateOrder.day(value(row, c.valueDay), monthFirst: monthFirst), account: value(row, c.otherAccount), bic: value(row, c.otherBank))))
            if !["", "0", "0,00", "0.00"].contains(value(row, c.split)) { divided += 1 }
            if let balance = Money.parse(value(row, c.balance)) { groups[key]!.balances.append(.init(date: date, cents: balance)) }
        }
        let accounts = order.compactMap { groups[$0] }.map { group in
            var account = group.account
            // The list runs either way. The last booking of the last day has the current balance.
            if let first = group.balances.first, let last = group.balances.last, let day = group.balances.map(\.date).max() {
                account.closing = first.date >= last.date ? group.balances.first { $0.date == day } : group.balances.last { $0.date == day }
            }
            return account
        }
        let notes = divided > 0 ? [loc("\(divided) Umsätze waren in \(c.app) aufgeteilt. Bitte prüfe, ob sie nicht doppelt zählen.")] : []
        return ImportFile(app: c.app, accounts: accounts, notes: notes)
    }

    /// "#urlaub #auto" or "urlaub, auto".
    private static func tags(_ text: String) -> String {
        let parts = text.contains("#") ? text.split(whereSeparator: { $0 == "#" || $0 == "," || $0 == ";" }) : text.split(whereSeparator: { $0 == "," || $0 == ";" })
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    struct Columns {
        var app = "CSV-Datei"
        var date = 0, amount = 0, purpose: [Int] = []
        var payee: Int?, payer: Int?, currency: Int?, category: Int?, subcategory: Int?, note: Int?, tags: Int?
        /// The own account. Many files only have the one of the other side.
        var account: Int?, bankCode: Int?, accountName: Int?, balance: Int?
        var sign: Int?, status: Int?, id: Int?, parent: Int?, transfer: Int?, split: Int?
        /// The account of the other side, and what else the bank says.
        var kind: Int?, valueDay: Int?, otherAccount: Int?, otherBank: Int?
        /// What stands between the levels of a category.
        var levels: Set<Character> = ["\\"]
        var isEnglish = false
        /// Amounts like 6543.14 with the direction in another column.
        var isPlain = false

        func isPending(_ status: String) -> Bool {
            switch app {
            case "Banking4": !["", "BOOK"].contains(status.uppercased())
            default: ["ja", "yes", "true", "1", "vorgemerkt", "pending"].contains(status.lowercased())
            }
        }

        init?(_ header: [String]) {
            let names = header.map { name in
                String(name.lowercased().replacingOccurrences(of: "\u{FEFF}", with: "").prefix(while: { $0 != "(" })).trimmingCharacters(in: .whitespaces)
            }
            func find(_ options: String...) -> Int? {
                for option in options { if let i = names.firstIndex(of: option) { return i } }
                return nil
            }
            func has(_ wanted: String...) -> Bool { wanted.allSatisfy(names.contains) }
            func starts(_ text: String) -> Bool { names.starts(with: text.split(separator: ";").map(String.init)) }

            if has("bookgdt", "amt", "cdtdbtind") {
                (app, isPlain, levels) = ("Banking4", true, [":"])
                (date, amount, sign, currency) = (find("bookgdt")!, find("amt")!, find("cdtdbtind"), find("amtccy"))
                (payee, purpose, category, note) = (find("rmtdnm"), [find("rmtinf") ?? find("bookgtxt")].compactMap(\.self), find("category"), find("notes"))
                (account, bankCode, status, id, parent) = (find("ownracctiban") ?? find("ownracctno"), find("ownracctbankcode"), find("bookgsts"), find("id"), find("btchid"))
                return
            }
            guard let date = find("buchungstag", "buchungsdatum", "booking date", "datum", "buchung", "date"),
                  let amount = find("betrag", "umsatz", "amount") else { return nil }
            (self.date, self.amount) = (date, amount)
            payee = find("name", "empfänger", "auftraggeber/empfänger", "empfänger/auftraggeber", "beguenstigter/zahlungspflichtiger",
                         "begünstigter/zahlungspflichtiger", "beguenstigter/auftraggeber", "begünstigter/auftraggeber", "begünstigter/absender - name",
                         "name zahlungsbeteiligter", "zahlungsempfänger*in", "payee", "partner name", "counterparty")
            payer = find("zahlungspflichtige*r")
            purpose = [find("verwendungszweck", "zweck", "beschreibung", "purpose", "reason", "payment reference", "buchungstext", "description")].compactMap(\.self)
            currency = find("währung", "waehrung", "currency", "betrag - währung")
            category = find("kategorie", "category")
            note = find("notiz", "kommentar", "note", "comment")
            status = find("vormerkung", "vorgemerkt", "pending")
            sign = find("soll/haben", "s/h")
            valueDay = find("wertstellung", "valuta", "valutadatum", "valuta-datum", "value date")
            kind = [find("umsatzart", "umsatztyp", "buchungstext")].compactMap(\.self).first { !purpose.contains($0) }
            otherAccount = find("kontonummer/iban", "iban zahlungsbeteiligter", "iban")
            otherBank = find("bic", "bic zahlungsbeteiligter")

            if starts("datum;wertstellung;kategorie;name;verwendungszweck;konto;bank;betrag;währung")
                || starts("date;value date;category;name;purpose;account;bank;amount;currency") {
                // "Konto" is the account of the other side here.
                app = "MoneyMoney"
                (otherAccount, otherBank) = (find("konto", "account"), find("bank"))
            } else if has("referenzkonto", "analyse-hauptkategorie") || has("account number", "analysis main category") {
                (app, isEnglish) = ("Finanzguru", has("account number"))
                (account, accountName, balance) = (find("referenzkonto", "account number"), find("name referenzkonto", "account name"), find("kontostand", "balance"))
                (category, subcategory) = (find("analyse-hauptkategorie", "analysis main category"), find("analyse-unterkategorie", "analysis sub category"))
                (transfer, tags) = (find("analyse-umbuchung", "analysis transfer"), find("tags"))
                (id, parent) = (find("buchungs-id", "booking id"), find("referenz-original-id", "parent booking id"))
            } else if has("konto", "valuta", "zweck", "unterkategorie") || has("account", "value date", "reason", "subcategory") {
                app = "Outbank"
                (account, accountName, subcategory, tags) = (find("konto", "account"), nil, find("unterkategorie", "subcategory"), find("tags"))
            } else if has("kontonummer", "verwendungszweckzeile 1") {
                app = "StarMoney"
                (account, bankCode, subcategory) = (find("kontonummer"), find("bankleitzahl"), find("unterkategorie"))
                purpose = (1...14).compactMap { find("verwendungszweckzeile \($0)") }
                split = find("splittbuchung - originalbetrag")
            } else if starts("datum;name;verwendungszweck;betrag;währung;kategorie;notiz") {
                app = "FinanzVault"
            }
        }
    }
}

public enum ImportCategory {
    /// FinanzVault has two levels: the first and the last one stay.
    static func path(_ parts: [String]) -> String {
        // Its own export already has the separator.
        let parts = parts.flatMap { $0.components(separatedBy: CategoryTree.separator) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = parts.first, let last = parts.last else { return "" }
        return parts.count == 1 || first == last ? first : first + CategoryTree.separator + last
    }

    public static func isTransfer(_ path: String) -> Bool {
        ["umbuchung", "umbuchungen"].contains((path.components(separatedBy: CategoryTree.separator).last ?? "").lowercased())
    }
}

/// 12/6/26 is June or December, depending on where the file comes from.
enum DateOrder {
    static func monthFirst(_ dates: [String], usual: Bool) -> Bool {
        let parts = dates.map { $0.split(separator: "/").map { Int($0) ?? 0 } }.filter { $0.count == 3 }
        if parts.contains(where: { $0[0] > 12 }) { return false }
        if parts.contains(where: { $0[1] > 12 }) { return true }
        return usual
    }

    /// Also reads a day with a time after it and the day numbers of Excel.
    static func day(_ text: String, monthFirst: Bool) -> Date? {
        let day = String(text.prefix { $0 != " " && $0 != "T" })
        let parts = day.split(separator: "/")
        if monthFirst, parts.count == 3 { return Day.parse("\(parts[1]).\(parts[0]).\(parts[2])") }
        return Day.parse(day) ?? Workbook.day(day)
    }
}
