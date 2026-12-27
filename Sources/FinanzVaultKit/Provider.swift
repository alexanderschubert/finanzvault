import Foundation

/// Banks, payment services and card brands. The app shows two letters on a
/// color for them, never their logos: those belong to the companies.
public struct Provider: Identifiable, Sendable {
    public let id: String, short: String, name: String, color: UInt32
    let aliases: [String]
    /// How it may be called in a booking: o2 collects its money as Telefónica.
    public var otherNames: [String] { aliases }

    init(_ id: String, _ short: String, _ name: String, _ color: UInt32, _ aliases: [String]) {
        self.id = id; self.short = short; self.name = name; self.color = color; self.aliases = aliases.map(CategoryRule.fold)
    }

    /// The provider named in the first of these texts that names one.
    public static func find(in texts: String...) -> Provider? {
        for text in texts {
            let words = CategoryRule.fold(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            let padded = " \(words) "
            var best: (Provider, Int)?
            for provider in all {
                for alias in provider.aliases where alias.count > (best?.1 ?? 0) {
                    let name = alias.replacingOccurrences(of: "-", with: " ")
                    // Short names only as whole words, so "Sparing" is not ING.
                    if name.count <= 5 ? padded.contains(" \(name) ") : words.contains(name) { best = (provider, alias.count) }
                }
            }
            if let best { return best.0 }
        }
        return nil
    }

    public static func with(id: String) -> Provider? { all.first { $0.id == id } }

    public static let all: [Provider] = [
        .init("sparkasse", "SP", "Sparkasse", 0xFF0000, ["sparkasse"]),
        .init("volksbank", "VR", "Volksbank Raiffeisenbank", 0x003D8F, ["volksbank", "raiffeisen", "vr bank", "vr-bank"]),
        .init("deutsche-bank", "DB", "Deutsche Bank", 0x0018A8, ["deutsche bank"]),
        .init("commerzbank", "CO", "Commerzbank", 0xFFCC33, ["commerzbank"]),
        .init("ing", "IN", "ING", 0xFF6200, ["ing", "ing diba", "diba"]),
        .init("dkb", "DK", "DKB", 0x1A6FC4, ["dkb", "deutsche kreditbank"]),
        .init("postbank", "PO", "Postbank", 0xFFCC00, ["postbank"]),
        .init("hypovereinsbank", "HV", "HypoVereinsbank", 0xE2001A, ["hypovereinsbank", "unicredit", "hvb"]),
        .init("comdirect", "CD", "comdirect", 0xFFDD00, ["comdirect"]),
        .init("consorsbank", "CS", "Consorsbank", 0x0097D7, ["consorsbank"]),
        .init("targobank", "TA", "TARGOBANK", 0x0B4EA2, ["targobank"]),
        .init("santander", "SA", "Santander", 0xEC0000, ["santander"]),
        .init("norisbank", "NO", "norisbank", 0x00508F, ["norisbank"]),
        .init("sparda-bank", "SD", "Sparda-Bank", 0x0072BC, ["sparda"]),
        .init("psd-bank", "PS", "PSD Bank", 0xF08300, ["psd"]),
        .init("gls-bank", "GL", "GLS Bank", 0x009E73, ["gls"]),
        .init("triodos", "TI", "Triodos Bank", 0x0A7D3E, ["triodos"]),
        .init("apobank", "AP", "apoBank", 0xD6001C, ["apobank", "apo bank", "ärztebank"]),
        .init("bbbank", "BB", "BBBank", 0x00629B, ["bbbank", "bb bank"]),
        .init("dz-bank", "DZ", "DZ Bank", 0x00479D, ["dz bank"]),
        .init("degussa-bank", "DG", "Degussa Bank", 0x0057A8, ["degussa"]),
        .init("deka", "DE", "DekaBank", 0x00A859, ["deka"]),
        .init("hsbc", "HS", "HSBC", 0xDB0011, ["hsbc"]),
        .init("barclays", "BA", "Barclays", 0x00AEEF, ["barclays"]),
        .init("n26", "N2", "N26", 0x36A18B, ["n26"]),
        .init("revolut", "RE", "Revolut", 0x0075EB, ["revolut"]),
        .init("bunq", "BU", "bunq", 0x3AC98A, ["bunq"]),
        .init("vivid", "VI", "Vivid Money", 0x6D28D9, ["vivid"]),
        .init("trade-republic", "TR", "Trade Republic", 0x111111, ["trade republic"]),
        .init("scalable-capital", "SC", "Scalable Capital", 0x1D2D50, ["scalable"]),
        .init("tomorrow", "TO", "Tomorrow Bank", 0x0F766E, ["tomorrow"]),
        .init("c24", "C2", "C24 Bank", 0x1F1F1F, ["c24"]),
        .init("openbank", "OP", "Openbank", 0xE2001A, ["openbank"]),
        .init("paypal", "PY", "PayPal", 0x003087, ["paypal"]),
        .init("klarna", "KL", "Klarna", 0xFFB3C7, ["klarna"]),
        .init("wise", "WI", "Wise", 0x9FE870, ["wise"]),
        .init("amazon-pay", "AM", "Amazon Pay", 0xFF9900, ["amazon"]),
        .init("visa", "VS", "Visa", 0x1A1F71, ["visa"]),
        .init("mastercard", "MC", "Mastercard", 0xEB001B, ["mastercard"]),
        .init("american-express", "AE", "American Express", 0x006FCF, ["american express", "amex"]),
        .init("hanseatic-bank", "HA", "Hanseatic Bank", 0xE30613, ["hanseatic"]),
        .init("advanzia", "AD", "Advanzia Bank", 0x003A70, ["advanzia bank"]),
        .init("bank-norwegian", "NW", "Bank Norwegian", 0xE60000, ["norwegian"]),
        .init("o2", "O2", "o2 My Handy", 0x0019A5, ["o2", "my handy", "telefonica"]),
        .init("riverty", "RI", "Riverty", 0x00594C, ["riverty", "afterpay"]),
        .init("ratepay", "RP", "Ratepay", 0xE4003A, ["ratepay"]),
        .init("easycredit", "EC", "easyCredit", 0x005BAA, ["easycredit", "teambank"]),
        .init("consors-finanz", "CF", "Consors Finanz", 0x009490, ["consors finanz"]),
        .init("auxmoney", "AU", "auxmoney", 0x00A5B5, ["auxmoney"]),
        .init("santander-consumer", "SO", "Santander Consumer Bank", 0xEC0000, ["santander consumer"]),
        .init("bmw-bank", "BM", "BMW Bank", 0x1C69D4, ["bmw"]),
        .init("mercedes-benz-bank", "ME", "Mercedes-Benz Bank", 0x222222, ["mercedes"]),
        .init("volkswagen-bank", "VO", "Volkswagen Bank", 0x001E50, ["volkswagen", "vw bank"]),
    ]
}
