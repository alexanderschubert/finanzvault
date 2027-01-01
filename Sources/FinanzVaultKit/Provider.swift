import Foundation

/// Banks, payment services and card brands. A tile shows the logo from the asset catalog,
/// or two letters on a color when there is none (docs/provider-logos.md).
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

    /// The company behind a contract that has a logo here, or a bank. The provider goes first, then the name of the contract.
    /// Companies count only as whole words: "NetCologne Telekommunikation" is not Telekom, and the first of January is not 1&1.
    public static func find(contract texts: String...) -> Provider? {
        for text in texts {
            let folded = CategoryRule.fold(text)
            let words = " " + folded.split { !$0.isLetter && !$0.isNumber && $0 != "&" && $0 != "+" }.joined(separator: " ") + " "
            let company = companies.flatMap { one in one.aliases.filter { words.contains(" \($0) ") }.map { (one, $0.count) } }.max { $0.1 < $1.1 }
            let bank = find(in: text)
            // Both named: the longer name says more, so "Deutsche Bank" stays the bank.
            if let company, let bank { return company.1 > (bank.aliases.filter { folded.contains($0) }.map(\.count).max() ?? 0) ? company.0 : bank }
            if let found = company?.0 ?? bank { return found }
        }
        return nil
    }

    /// The company that got or sent the money of a booking. At PayPal and the like it is the shop, not the service.
    public static func find(payee: String, purpose: String) -> Provider? {
        find(contract: ContractFinder.name(payee: payee, purpose: purpose), payee)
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

    public static let payback = companies.first { $0.id == "payback" }!

    /// For contracts and PAYBACK, so nobody can choose them as a bank. A picture shows only with a logo of your own (docs/provider-logos.md).
    public static let companies: [Provider] = [
        .init("telekom", "TE", "Telekom", 0xE20074, ["telekom", "telekom deutschland"]),
        .init("vodafone", "VF", "Vodafone", 0xE60000, ["vodafone"]),
        .init("1und1", "11", "1&1", 0x003D8F, ["1&1", "1und1"]),
        .init("netflix", "NX", "Netflix", 0xE50914, ["netflix"]),
        .init("spotify", "SY", "Spotify", 0x1ED760, ["spotify"]),
        .init("youtube", "YT", "YouTube", 0xFF0000, ["youtube", "youtubepremium"]),
        .init("apple", "AA", "Apple", 0x111111, ["apple"]),
        .init("apple-music", "AU", "Apple Music", 0xFA243C, ["apple music"]),
        .init("icloud", "IC", "iCloud", 0x3693F3, ["icloud"]),
        .init("google", "GO", "Google", 0x4285F4, ["google"]),
        .init("sky", "SK", "Sky", 0x0072C9, ["sky", "sky deutschland"]),
        .init("dazn", "DZ", "DAZN", 0x111111, ["dazn"]),
        .init("audible", "AB", "Audible", 0xF8991C, ["audible"]),
        .init("rtl", "RT", "RTL+", 0xFA002E, ["rtl", "rtl+", "rtl interactive"]),
        .init("deutsche-bahn", "BN", "Deutsche Bahn", 0xF01414, ["deutsche bahn", "db vertrieb", "db fernverkehr", "bahncard"]),
        .init("dropbox", "DX", "Dropbox", 0x0061FF, ["dropbox"]),
        .init("github", "GH", "GitHub", 0x181717, ["github"]),
        .init("claude", "CL", "Claude AI", 0xD97757, ["claude ai", "claude pro", "claude max"]),
        .init("anthropic", "AN", "Anthropic", 0x191919, ["anthropic"]),
        .init("playstation", "PL", "PlayStation", 0x0070D1, ["playstation", "sony interactive"]),
        .init("steam", "ST", "Steam", 0x111111, ["steam", "steamgames"]),
        .init("ionos", "IO", "IONOS", 0x003D8F, ["ionos"]),
        .init("hetzner", "HE", "Hetzner", 0xD50C2D, ["hetzner"]),
        .init("netcup", "NC", "netcup", 0x056473, ["netcup"]),
        .init("telegram", "TG", "Telegram", 0x26A5E4, ["telegram"]),
        .init("lidl", "LI", "Lidl", 0x0050AA, ["lidl"]),
        .init("deezer", "DR", "Deezer", 0xA238FF, ["deezer"]),
        .init("tidal", "TL", "TIDAL", 0x111111, ["tidal"]),
        .init("crunchyroll", "CR", "Crunchyroll", 0xFF5E00, ["crunchyroll"]),
        .init("paramount", "PP", "Paramount+", 0x0064FF, ["paramount", "paramount+"]),
        .init("payback", "PB", "PAYBACK", 0x003EB0, ["payback"]),
        .init("vattenfall", "VA", "Vattenfall", 0x2071B5, ["vattenfall"]),
        .init("eon", "EO", "E.ON", 0xEA1B0A, ["e on", "eon"]),
        .init("enbw", "EN", "EnBW", 0x000099, ["enbw"]),
        .init("rwe", "RW", "RWE", 0x1D4477, ["rwe"]),
        .init("lichtblick", "LB", "LichtBlick", 0xE85E21, ["lichtblick"]),
        .init("octopus-energy", "OE", "Octopus Energy", 0x180048, ["octopus energy"]),
        .init("yello", "YE", "Yello", 0xFFD500, ["yello", "yello strom"]),
        .init("tibber", "TB", "Tibber", 0x23B8CC, ["tibber"]),
        .init("ewe", "EW", "EWE", 0x00A0DC, ["ewe"]),
        .init("swm", "SW", "Stadtwerke München", 0x0A2F73, ["swm", "stadtwerke münchen"]),
        .init("allianz", "AZ", "Allianz", 0x003781, ["allianz"]),
        .init("adac", "AC", "ADAC", 0xFFCC00, ["adac"]),
        .init("huk-coburg", "HU", "HUK-Coburg", 0xFFD800, ["huk", "huk coburg", "huk24"]),
        .init("axa", "AX", "AXA", 0x00008F, ["axa"]),
        .init("ergo", "ER", "ERGO", 0x8E0038, ["ergo"]),
        .init("debeka", "DB", "Debeka", 0x005CA9, ["debeka"]),
        .init("ruv", "RV", "R+V", 0x003399, ["r+v", "ruv"]),
        .init("signal-iduna", "SI", "Signal Iduna", 0x003399, ["signal iduna"]),
        .init("generali", "GE", "Generali", 0xC21B17, ["generali"]),
        .init("hdi", "HD", "HDI", 0x006729, ["hdi"]),
        .init("devk", "DV", "DEVK", 0x008C45, ["devk"]),
        .init("provinzial", "PZ", "Provinzial", 0x009A3D, ["provinzial"]),
        .init("cosmosdirekt", "CM", "CosmosDirekt", 0x003C7D, ["cosmosdirekt", "cosmos direkt"]),
        .init("zurich", "ZU", "Zurich Insurance", 0x2167AE, ["zurich insurance", "zurich versicherung", "zurich gruppe"]),
        .init("vgh", "VG", "VGH", 0x005CA9, ["vgh"]),
        .init("wuerttembergische", "WU", "Württembergische", 0x004E9E, ["württembergische"]),
        .init("continentale", "CO", "Continentale", 0x004F9F, ["continentale"]),
        .init("barmenia", "BM", "Barmenia", 0x005DA9, ["barmenia"]),
        .init("alte-leipziger", "AL", "Alte Leipziger", 0x00467F, ["alte leipziger"]),
        .init("techniker", "TK", "Techniker Krankenkasse", 0x009EE3, ["techniker krankenkasse", "die techniker"]),
        .init("aok", "AO", "AOK", 0x005E3F, ["aok"]),
        .init("dak", "DA", "DAK-Gesundheit", 0xEF7D00, ["dak"]),
        .init("ikk-classic", "IK", "IKK classic", 0x00508F, ["ikk classic"]),
        .init("schwaebisch-hall", "SH", "Bausparkasse Schwäbisch Hall", 0xE2001A, ["bausparkasse schwäbisch hall"]),
        .init("congstar", "CG", "congstar", 0x111111, ["congstar"]),
        .init("freenet", "FN", "freenet", 0x84BC34, ["freenet"]),
        .init("aldi-talk", "AT", "ALDI TALK", 0x00005F, ["aldi talk"]),
        .init("magentatv", "MT", "MagentaTV", 0xE20074, ["magentatv", "magenta tv"]),
        .init("pyur", "PU", "PŸUR", 0x111111, ["pyur"]),
        .init("deutsche-glasfaser", "DF", "Deutsche Glasfaser", 0x003D7C, ["deutsche glasfaser"]),
        .init("amazon-prime", "PR", "Amazon Prime", 0x00A8E1, ["amazon prime", "prime video", "amzn prime"]),
        .init("disney", "DP", "Disney+", 0x0A1A4A, ["disney+", "disney", "disneyplus"]),
        .init("waipu", "WT", "waipu.tv", 0x2D0E6B, ["waipu", "waiputv"]),
        .init("microsoft", "MI", "Microsoft", 0x5E5E5E, ["microsoft"]),
        .init("adobe", "AE", "Adobe", 0xFF0000, ["adobe"]),
        .init("openai", "OA", "OpenAI", 0x111111, ["openai", "chatgpt"]),
        .init("linkedin", "LN", "LinkedIn", 0x0A66C2, ["linkedin"]),
        .init("strato", "SR", "STRATO", 0xF80000, ["strato"]),
        .init("nintendo", "NI", "Nintendo", 0xE60012, ["nintendo"]),
        .init("xbox", "XB", "Xbox", 0x107C10, ["xbox"]),
        .init("fitx", "FX", "FitX", 0xF28C00, ["fitx"]),
    ]
}
