import Foundation

/// Finds payee, IBAN, amount, and purpose in a text: from the clipboard, a photo of a bill, or
/// the QR code on it. What is not clear stays empty. The person checks everything before sending.
public struct SlipFields: Equatable, Sendable {
    public var payee = "", iban = "", purpose = "", cents: Int?
    public var isEmpty: Bool { payee.isEmpty && iban.isEmpty && purpose.isEmpty && cents == nil }
    /// The text had more than one IBAN, so the first one may be the wrong one.
    public var hasMoreIBANs = false
    public init() {}
}

public enum SlipReader {
    public static func read(_ text: String) -> SlipFields {
        code(text) ?? words(text)
    }

    // MARK: QR codes

    /// "GiroCode", the code on German bills, and the older "BezahlCode".
    public static func code(_ text: String) -> SlipFields? {
        var out = SlipFields()
        let lines = text.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        func line(_ i: Int) -> String { i < lines.count ? lines[i] : "" }
        if lines.first == "BCD", line(3) == "SCT" {
            guard IBAN.isValid(line(6)) else { return nil }
            (out.payee, out.iban) = (line(5), IBAN.clean(line(6)))
            if line(7).hasPrefix("EUR") { out.cents = BankStatement.cents(String(line(7).dropFirst(3))) }
            out.purpose = line(9).isEmpty ? line(10) : line(9)
            return out
        }
        guard text.lowercased().hasPrefix("bank://"), let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        func value(_ name: String) -> String { parts.queryItems?.first { $0.name.lowercased() == name }?.value?.replacing("+", with: " ") ?? "" }
        guard IBAN.isValid(value("iban")) else { return nil }
        (out.payee, out.iban, out.purpose, out.cents) = (value("name"), IBAN.clean(value("iban")), value("reason"), BankStatement.cents(value("amount")))
        return out
    }

    // MARK: Text

    private static func words(_ text: String) -> SlipFields {
        let lines = text.components(separatedBy: .newlines).map(BankStatement.squeeze).filter { !$0.isEmpty }
        var out = SlipFields()
        let ibans = lines.enumerated().flatMap { i, line in find(in: line).map { (line: i, iban: $0) } }
        if let first = ibans.first {
            out.iban = first.iban
            out.hasMoreIBANs = Set(ibans.map(\.iban)).count > 1
        }
        out.payee = value(of: ["zahlungsempfänger", "empfänger", "begünstigter", "begünstigte", "kontoinhaber", "kontoinhaberin", "inhaber", "name", "an", "payee", "beneficiary", "account holder"], in: lines) ?? ""
        // "Erika Beispiel" in the line above the IBAN.
        if out.payee.isEmpty, let at = ibans.first?.line, at > 0, lines[at - 1].wholeMatch(of: /[\p{L}][\p{L} .&'\-]{2,69}/) != nil, lines[at - 1].contains(" "), !isLabel(lines[at - 1]) { out.payee = lines[at - 1] }
        if !find(in: out.payee).isEmpty { out.payee = "" }
        if let purpose = value(of: ["verwendungszweck", "zweck", "betreff", "referenz", "reference"], in: lines) { out.purpose = purpose } else if
            let number = value(of: ["rechnungsnummer", "rechnungs-nr.", "rechnungs-nr", "rechnungsnr.", "rechnung nr.", "rechnung nr", "invoice number"], in: lines) { out.purpose = "Rechnung \(number)" }
        out.cents = amount(lines)
        return out
    }

    private static let labels = ["iban", "bic", "bank", "betrag", "summe", "konto", "bankverbindung", "empfänger", "zahlungsempfänger", "verwendungszweck", "zweck", "betreff", "datum", "rechnungsnummer", "rechnung", "swift", "kontoinhaber"]
    private static func isLabel(_ line: String) -> Bool { labels.contains { line.lowercased().hasPrefix($0) } }

    /// "Empfänger: Erika", or the label alone and the value in the next line.
    private static func value(of names: [String], in lines: [String]) -> String? {
        for name in names {
            for (i, line) in lines.enumerated() {
                let lower = line.lowercased()
                guard lower.hasPrefix(name) else { continue }
                let rest = line.dropFirst(name.count), text = rest.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
                if rest.isEmpty || text.isEmpty {
                    if i + 1 < lines.count, !isLabel(lines[i + 1]) { return lines[i + 1] }
                } else if rest.drop(while: { $0 == " " }).first == ":" { return text }
            }
        }
        return nil
    }

    /// Only with a right checksum. A camera sometimes reads O for 0.
    private static func find(in line: String) -> [String] {
        var out: [String] = []
        let upper = Array(line.uppercased())
        for start in upper.indices where upper[start].isLetter && upper[start].isASCII && (start == 0 || !upper[start - 1].isLetter && !upper[start - 1].isNumber) {
            let rest = String(upper[start...].prefix(60).filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
            guard let length = IBAN.length(of: String(rest.prefix(2))), rest.count >= length else { continue }
            let raw = String(rest.prefix(length)), fixed = raw.hasPrefix("DE") ? "DE" + String(raw.dropFirst(2)).replacing("O", with: "0").replacing("I", with: "1") : raw
            if let good = [raw, fixed].first(where: { IBAN.isValid($0) }) { out.append(good) }
        }
        return out
    }

    /// The amount beside a word for it, else the only one in euros.
    private static func amount(_ lines: [String]) -> Int? {
        func amounts(_ line: String) -> [(cents: Int, isEuro: Bool)] {
            line.matches(of: /(€|EUR)? ?(\d[\d.,]*) ?(€|EUR|Euro)?/).compactMap { m in
                // The whole run of digits, so a day or an account number is never cut into an amount.
                let isEuro = m.1 != nil || m.3 != nil, number = m.2.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
                guard number.wholeMatch(of: /\d{1,3}(?:\.\d{3})+,\d{2}|\d+[.,]\d{2}|\d+/) != nil, isEuro || number.contains(","), let cents = Money.parse(number), cents > 0 else { return nil }
                return (cents, isEuro)
            }
        }
        let taxes = /netto|mwst|ust\b|umsatzsteuer|steuer/
        for name in ["zu zahlen", "zahlbetrag", "überweisungsbetrag", "rechnungsbetrag", "gesamtbetrag", "gesamtsumme", "endbetrag", "betrag", "summe", "gesamt", "total", "amount"] {
            for (i, line) in lines.enumerated() where line.lowercased().contains(name) && line.lowercased().firstMatch(of: taxes) == nil {
                if let last = amounts(line).last { return last.cents }
                // The label alone, and the amount below.
                if line.count < name.count + 12, i + 1 < lines.count, let next = amounts(lines[i + 1]).first { return next.cents }
            }
        }
        let all = Set(lines.flatMap(amounts).filter(\.isEuro).map(\.cents))
        return all.count == 1 ? all.first : nil
    }
}
