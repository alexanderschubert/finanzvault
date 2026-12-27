import Foundation
import Testing
@testable import FinanzVaultKit

struct BookingDetailsTests {
    let day = Day.parse("21.12.2026")!

    @Test func olderFormat() {
        let s = MT940.read(Data(":60F:C261220EUR100,00\r\n:61:2612221221D5,00N033NONREF\r\n:86:116?00ECHTZEITUEBERWEISUNG?20SVWZ+Einkaufen?30BELADEBEXXX?31DE02120300000000202051?32Erika Beispiel\r\n:62F:C261221EUR95,00\r\n-".utf8))
        let d = s.bookings[0].details
        #expect(d.kind == "Echtzeitüberweisung" && d.value == Day.parse("22.12.2026") && d.account == "DE02120300000000202051" && d.bic == "BELADEBEXXX")
        #expect(s.bookings[0].date == day && s.bookings[0].purpose == "Einkaufen")
    }

    @Test func newerFormat() throws {
        func side(_ name: String, _ iban: String) -> String { "<\(name)><Nm>\(name)</Nm></\(name)><\(name)Acct><Id><IBAN>\(iban)</IBAN></Id></\(name)Acct>" }
        let text = "<Document><BkToCstmrAcctRpt><Rpt><Ntry><Amt Ccy=\"EUR\">5.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><Sts>BOOK</Sts><BookgDt><Dt>2026-12-21</Dt></BookgDt><ValDt><Dt>2026-12-22</Dt></ValDt><NtryDtls><TxDtls><RltdPties>\(side("Dbtr", "DE00OWN"))\(side("Cdtr", "DE02120300000000202051"))</RltdPties><RltdAgts><CdtrAgt><FinInstnId><BIC>BELADEBEXXX</BIC></FinInstnId></CdtrAgt></RltdAgts></TxDtls></NtryDtls><AddtlNtryInf>ECHTZEIT-UEBERWEISUNG</AddtlNtryInf></Ntry></Rpt></BkToCstmrAcctRpt></Document>"
        let d = try Camt.read(Data(text.utf8)).bookings[0].details
        #expect(d.kind == "Echtzeit-Überweisung" && d.value == Day.parse("22.12.2026") && d.account == "DE02120300000000202051" && d.bic == "BELADEBEXXX")
    }

    @Test func storedBookingsGetOnlyWhatIsClear() {
        func item(_ payee: String, _ cents: Int) -> ImportedBooking { .init(date: day, payee: payee, purpose: "", cents: cents, details: .init(kind: payee)) }
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let list = [item("A", -1), item("B", -2), item("C", -3), item("D", -3), item("E", -3)]
        let found = BookingDetails.matches(list, [(a, list[0].key, day, -1), (b, "other text", day, -2), (c, "x", day, -3), (d, list[3].key, day, -3), (e, "y", Day.parse("20.12.2026")!, -3)])
        #expect(found[a]?.kind == "A" && found[b]?.kind == "B" && found[c] == nil && found[d]?.kind == "D" && found[e] == nil)
    }
}

/// Older tests compare everything but the details.
extension ImportedBooking { var plain: ImportedBooking { var b = self; b.details = .init(); return b } }
extension BankStatement { var plain: BankStatement { var s = self; (s.bookings, s.pending) = (bookings.map(\.plain), pending.map(\.plain)); return s } }
