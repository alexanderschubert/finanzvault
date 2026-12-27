import Foundation
import Testing
@testable import FinanzVaultKit

/// All names, numbers and texts are made up. The headers are the ones the apps write.
@Suite struct ImportFileTests {
    private func read(_ text: String) throws -> ImportFile { try ImportFile.read(Data(text.utf8)) }
    private func day(_ text: String) -> Date { Day.parse(text)! }

    @Test func moneyMoney() throws {
        let file = try read("\u{FEFF}Datum;Wertstellung;Kategorie;Name;Verwendungszweck;Konto;Bank;Betrag;Währung\r\n"
            + "24.12.2026;28.12.2026;\"Haushalt\\Lebensmittel\";\"Markt am Eck\";\"Danke; bis bald\";DE02120300000000202051;BYLADEM1001;-1.012,34;EUR\r\n"
            + "23.12.2026;23.12.2026;Umbuchungen;Ich;Sparen;;;50,00;EUR\r\n")
        #expect(file.app == "MoneyMoney")
        #expect(file.accounts.count == 1)
        // The account in the file belongs to the other side.
        #expect(file.accounts[0].number.isEmpty)
        let b = file.accounts[0].result.bookings
        #expect(b[0].plain == ImportedBooking(date: day("24.12.2026"), payee: "Markt am Eck", purpose: "Danke; bis bald", cents: -101234, category: "Haushalt › Lebensmittel"))
        #expect(b[1].isTransfer)
    }

    @Test func moneyMoneyEnglish() throws {
        let file = try read("Date;Value date;Category;Name;Purpose;Account;Bank;Amount;Currency\n24.12.2026;24.12.2026;Food;Shop;x;;;-1,00;EUR\n")
        #expect(file.app == "MoneyMoney")
        #expect(file.accounts[0].result.bookings.first?.purpose == "x")
    }

    @Test func outbank() throws {
        let header = "#;Konto;Datum;Valuta;Betrag;Währung;Name;Nummer;Bank;Zweck;Kategorie;Unterkategorie;Tags;Notiz;Originalbetrag;Buchungstext\n"
        let file = try read(header + "1;DE02120300000000202051;29.07.26;29.07.26;-250,00;EUR;\"Max\";\"DE1\";\"X\";\"Miete Juli\";\"Wohnen\";\"Miete\";\"#haus #fix\";\"Notiz\";;\n"
            + "2;DE02500105170137075030;28.07.26;;-25,97;EUR;;;;\"Laden\";\"Finanzen\";\"Umbuchung\";;;;\n")
        #expect(file.app == "Outbank")
        #expect(file.accounts.map(\.iban) == ["DE02120300000000202051", "DE02500105170137075030"])
        let b = file.accounts[0].result.bookings[0]
        #expect((b.category, b.tags, b.note, b.purpose, b.cents) == ("Wohnen › Miete", "haus, fix", "Notiz", "Miete Juli", -25000))
        #expect(file.accounts[1].result.bookings[0].isTransfer)
    }

    @Test func oldOutbankSkipsPending() throws {
        let file = try read("\"Buchungstext\";\"Währung\";\"Betrag\";\"Buchungstag\";\"Valuta-Datum\";\"Empfänger/Auftraggeber\";\"Bankleitzahl\";\"Kontonummer\";\"Verwendungszweck\";\"Vormerkung\";\"Kommentar\";\"Kategorie\"\n"
            + ";\"EUR\";\"-15,42\";\"31.12.2012\";\"02.01.2013\";\"Bank\";;;\"Entgelt\";\"Nein\";;\"Gebühren\"\n;\"EUR\";\"-9,00\";\"31.12.2012\";\"02.01.2013\";;;;\"x\";\"Ja\";;\n")
        #expect(file.accounts[0].result.bookings.map(\.payee) == ["Bank"])
        #expect(file.accounts[0].result.pending == 1)
        #expect(file.accounts[0].result.bookings[0].details.value.map(Day.text) == "02.01.2013")
    }

    @Test func sparkasseHasBothDays() throws {
        let file = try read("\"Auftragskonto\";\"Buchungstag\";\"Valutadatum\";\"Buchungstext\";\"Verwendungszweck\";\"Beguenstigter/Zahlungspflichtiger\";\"Kontonummer/IBAN\";\"BIC (SWIFT-Code)\";\"Betrag\";\"Waehrung\";\"Info\"\n"
            + "\"DE02120300000000202051\";\"24.12.26\";\"28.12.26\";\"KARTENZAHLUNG\";\"Einkauf\";\"Markt\";\"DE02500105170137075030\";\"INGDDEFFXXX\";\"-10,00\";\"EUR\";\"Umsatz gebucht\"\n")
        let b = file.accounts[0].result.bookings[0]
        #expect((Day.text(b.date), b.details.value.map(Day.text), b.details.kind) == ("24.12.2026", "28.12.2026", "Kartenzahlung"))
    }

    @Test func starMoney() throws {
        let file = try read("Kontonummer;Bankleitzahl;Betrag;Buchungstext;Betrag - Währung;Buchungstag;Begünstigter/Absender - Name;Kategorie;Kommentar;Splittbuchung - Originalbetrag;Unterkategorie;Verwendungszweckzeile 1;Verwendungszweckzeile 2\n"
            + "202051;12030000;-10,00;LASTSCHRIFT;EUR;24.12.2026;Stadtwerke;Wohnen;;;Strom;Abschlag Dezember 2026 Vert;rag 12\n")
        #expect(file.app == "StarMoney")
        let account = file.accounts[0]
        #expect(account.belongs(to: "DE02 1203 0000 0000 2020 51"))
        #expect(!account.belongs(to: "DE02 1203 0000 0000 2020 52"))
        let b = account.result.bookings[0]
        #expect((b.payee, b.purpose, b.category) == ("Stadtwerke", "Abschlag Dezember 2026 Vertrag 12", "Wohnen › Strom"))
    }

    static let finanzguru = "Buchungstag;Referenzkonto;Name Referenzkonto;Betrag;Kontostand;Waehrung;Beguenstigter/Auftraggeber;Verwendungszweck;Analyse-Hauptkategorie;Analyse-Unterkategorie;Analyse-Umbuchung;Buchungs-ID;Referenz-Original-ID;Tags;Notiz\n"

    @Test func finanzguru() throws {
        let file = try read(Self.finanzguru
            + "24.12.2026;DE02120300000000202051;Alltag;-10,00;90,00;EUR;Laden;a;Essen;Supermarkt;nein;3;;;\n"
            + "24.12.2026;DE02120300000000202051;Alltag;-4,00;;EUR;Laden;a;Essen;Obst;nein;4;3;;\n"
            + "24.12.2026;DE02120300000000202051;Alltag;-6,00;;EUR;Laden;a;Essen;Brot;nein;5;3;;\n"
            + "20.12.2026;DE02120300000000202051;Alltag;-50,00;100,00;EUR;Ich;b;Sparen;Vorsorge;ja;2;;;\n"
            + "20.12.2026;FG-77;Karte;-1,00;-1,00;EUR;Café;c;Essen;;nein;1;;;\n")
        #expect(file.app == "Finanzguru")
        #expect(file.accounts.map(\.name) == ["Alltag", "Karte"])
        #expect(file.accounts[0].result.bookings.map(\.cents) == [-1000, -5000])
        #expect(file.accounts[0].result.parts == 2)
        #expect(file.accounts[0].result.bookings.map(\.isTransfer) == [false, true])
        #expect(file.accounts[0].closing == DayBalance(date: day("24.12.2026"), cents: 9000))
        #expect(file.accounts[1].iban.isEmpty)
    }

    @Test func finanzguruEnglishDates() throws {
        let file = try read("Booking date,Account number,Account name,Amount,Balance,Currency,Counterparty,Purpose,Analysis main category,Analysis sub category,Analysis transfer\n"
            + "12/6/26,FG-1,Main,\"-1,234.50\",10.00,EUR,Shop,x,Food,,no\n")
        #expect(file.accounts[0].result.bookings.map(\.date) == [day("06.12.2026")])
        #expect(file.accounts[0].result.bookings.map(\.cents) == [-123450])
    }

    @Test func slashDates() {
        #expect(DateOrder.monthFirst(["12/24/26", "1/2/26"], usual: false))
        #expect(!DateOrder.monthFirst(["24/12/26", "1/2/26"], usual: true))
        #expect(!DateOrder.monthFirst(["1/2/26"], usual: false))
    }

    @Test func banking4() throws {
        let table = "Id,OwnrAcctIBAN,BookgDt,ValDt,Amt,AmtCcy,CdtDbtInd,RmtdNm,RmtInf,BookgSts,BtchBookg,BtchId,Category,Notes\r\n"
            + "1,DE02120300000000202051,2026-12-24,2026-12-24,1234.5,EUR,DBIT,Laden,\"a, b\",BOOK,true,,Essen:Markt,n\r\n"
            + "2,DE02120300000000202051,2026-12-24,2026-12-24,34.5,EUR,DBIT,Laden,a,BOOK,false,1,,\r\n"
            + "3,DE02120300000000202051,,,5,EUR,CRDT,x,a,PDNG,,,,\r\n4,DE02120300000000202051,2026-12-23,2026-12-23,7,EUR,CRDT,Oma,a,,,,,\r\n"
        let result = try read(table).accounts[0].result
        #expect(result.bookings.map(\.cents) == [-123450, 700])
        #expect(result.bookings[0].category == "Essen › Markt")
        #expect((result.pending, result.parts) == (1, 1))

        let json = try read(#"[{"BookgDt":"2026-12-24","Amt":"1.45","AmtCcy":"EUR","CdtDbtInd":"DBIT","RmtInf":"x","OwnrAcctNo":"202051"}]"#)
        #expect(json.accounts[0].result.bookings.map(\.cents) == [-145])
        #expect(json.accounts[0].number == "202051")
        // The specification itself has a comma too many here.
        let statement = try read(#"{"Acct":{"AcctIBAN":"DE02120300000000202051"},"Bals":[{"BalTpCd":"CLBD","BalAmt":"5.10","BalCdtDbtInd":"CRDT","BalDt":"2026-12-24"},],"Ntrys":[{"BookgDt":"2026-12-24","Amt":"1.45","AmtCcy":"EUR","CdtDbtInd":"CRDT"}]}"#)
        #expect(statement.accounts[0].closing?.cents == 510)
        #expect(statement.accounts[0].iban == "DE02120300000000202051")
    }

    @Test func statementsOfTwoAccounts() throws {
        func message(_ account: String, _ start: String, _ end: String) -> String {
            ":20:X\r\n:25:\(account)\r\n:60F:C261223EUR\(start)\r\n:61:2612241224D5,00NMSCNONREF\r\n:86:105?00LASTSCHRIFT?20Text?32Laden\r\n:62F:C261224EUR\(end)\r\n-\r\n"
        }
        let file = try read(message("12030000/0000202051", "10,00", "5,00") + message("DE02500105170137075030", "20,00", "15,00") + message("12030000/0000202051", "5,00", "0,00"))
        #expect(file.accounts.count == 2)
        #expect(file.accounts[0].result.bookings.count == 2)
        #expect(file.accounts[0].closing?.cents == 0)
        #expect(file.accounts[0].belongs(to: "DE02120300000000202051"))
        #expect(file.accounts[1].closing?.cents == 1500)
    }

    @Test func camt() throws {
        let file = try read("<?xml version=\"1.0\"?><Document><BkToCstmrStmt><Stmt><Acct><Id><IBAN>DE02120300000000202051</IBAN></Id></Acct><Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy=\"EUR\">7.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><Dt><Dt>2026-12-24</Dt></Dt></Bal><Ntry><Amt Ccy=\"EUR\">3.50</Amt><CdtDbtInd>DBIT</CdtDbtInd><Sts>BOOK</Sts><BookgDt><Dt>2026-12-24</Dt></BookgDt><AddtlNtryInf>Karte</AddtlNtryInf></Ntry></Stmt></BkToCstmrStmt></Document>")
        #expect(file.accounts[0].iban == "DE02120300000000202051")
        #expect(file.accounts[0].closing?.cents == -700)
        #expect(file.accounts[0].result.bookings.map(\.purpose) == ["Karte"])
    }

    @Test func ofx() throws {
        let file = try read("OFXHEADER:100\nDATA:OFXSGML\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>EUR<BANKACCTFROM><BANKID>12030000<ACCTID>202051<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>\n<STMTTRN>\n<TRNTYPE>DEBIT\n<DTPOSTED>20261224120000[+1:CET]\n<TRNAMT>-12.50\n<FITID>1\n<NAME>Tee &amp; Co\n<MEMO>Danke\n</STMTTRN>\n<STMTTRN><DTPOSTED>20261223<TRNAMT>100<NAME>Oma</STMTTRN></BANKTRANLIST><LEDGERBAL><BALAMT>87.50<DTASOF>20261224</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>")
        let account = file.accounts[0]
        #expect(account.result.bookings.map(\.cents) == [-1250, 10000])
        #expect(account.result.bookings[0].payee == "Tee & Co")
        #expect(account.closing?.cents == 8750)
        #expect(account.belongs(to: "DE02120300000000202051"))
    }

    @Test func qif() throws {
        let file = try read("!Account\nNAlltag\nTBank\n^\n!Type:Bank\nD24.12.2026\nT-1.012,50\nPLaden\nMDanke\nLEssen:Markt\n^\nD23.12'26\nT50,00\nL[Sparen]\n^\n!Type:Cat\nNEssen\n^\n")
        #expect(file.accounts.map(\.name) == ["Alltag"])
        let b = file.accounts[0].result.bookings
        #expect(b.map(\.cents) == [-101250, 5000])
        #expect((b[0].category, b[1].isTransfer) == ("Essen › Markt", true))
    }

    /// Made with Python's zipfile (deflate), in the layout Excel uses.
    @Test func excel() throws {
        let file = try ImportFile.read(#require(Data(base64Encoded: Samples.excel)))
        #expect(file.app == "Finanzguru")
        #expect(file.accounts[0].result.bookings.map(\.cents) == [-1230, 200000])
        #expect(file.accounts[0].result.bookings.map(\.date) == [day("24.12.2026"), day("01.12.2026")])
        #expect(file.accounts[0].result.bookings[0].payee == "Laden & Co")
        #expect(file.accounts[0].closing?.cents == 198770)
        #expect(throws: ImportProblem.self) { try ImportFile.read(#require(Data(base64Encoded: Samples.excel)).prefix(400)) }
    }

    @Test func xmlSpreadsheet() throws {
        let titles = ["Datum", "Wertstellung", "Kategorie", "Name", "Verwendungszweck", "Konto", "Bank", "Betrag", "Währung"]
        let head = titles.map { "<Cell><Data ss:Type=\"String\">\($0)</Data></Cell>" }.joined()
        let file = try read("<?xml version=\"1.0\"?><Workbook xmlns=\"urn:schemas-microsoft-com:office:spreadsheet\" xmlns:ss=\"urn:schemas-microsoft-com:office:spreadsheet\"><Worksheet><Table><Row>\(head)</Row><Row><Cell><Data ss:Type=\"DateTime\">2026-12-24T00:00:00.000</Data></Cell><Cell ss:Index=\"4\"><Data ss:Type=\"String\">Laden</Data></Cell><Cell ss:Index=\"8\"><Data ss:Type=\"Number\">-1.5</Data></Cell><Cell><Data ss:Type=\"String\">EUR</Data></Cell></Row></Table></Worksheet></Workbook>")
        #expect(file.app == "MoneyMoney")
        #expect(file.accounts[0].result.bookings == [ImportedBooking(date: day("24.12.2026"), payee: "Laden", purpose: "", cents: -150)])
    }

    @Test func overlappingFiles() throws {
        func file(_ account: String, _ rows: [String]) throws -> ImportFile {
            try read("Konto;Datum;Valuta;Betrag;Zweck;Unterkategorie\n" + rows.map { "\(account);\($0);;-1,00;x;\n" }.joined())
        }
        let a = try file("DE02120300000000202051", ["01.12.2026", "02.12.2026"]), b = try file("DE02120300000000202051", ["02.12.2026", "03.12.2026"])
        #expect(ImportFile.join([a, b]).accounts.map(\.result.bookings.count) == [3])
        #expect(ImportFile.join([a, try file("DE1", ["02.12.2026"])]).accounts.count == 2)
    }

    @Test(arguments: [("", nil), ("%PDF-1.7", ImportProblem.pdf), ("<html></html>", .unknown), ("{\"a\":1}", .unknown), ("PKxx", .broken),
                      ("Datum;Betrag\nx;y", .empty)] as [(String, ImportProblem?)])
    func refuses(_ text: String, _ problem: ImportProblem?) {
        if let problem { #expect(throws: problem) { try read(text) } } else { #expect(throws: CSVError.self) { try read(text) } }
    }

    @Test func manyBookingsStayFast() {
        let start = day("01.01.2010")
        let list = (0..<20_000).map { ImportedBooking(date: start.addingTimeInterval(Double($0 / 4) * 86_400 + 7200), payee: "A\($0)", purpose: "", cents: -$0 % 997) }
        let known = list.map { BankMatch.Known(key: "anders", date: $0.date, cents: $0.cents) }
        let clock = ContinuousClock()
        var rest = list
        let time = clock.measure { rest = BankMatch.fresh(list, known: known) }
        #expect(rest.isEmpty)
        #expect(time < .seconds(5))
    }
}
