import Foundation

/// A statement as a PDF, the way the bank sent it.
public struct BankDocument: Equatable, Sendable {
    public let pdf: Data
    public var from: Date?, to: Date?, created: Date?, year: Int?, number: Int?, name = ""
    /// The bank wants this back as proof that the document arrived.
    var receipt: Data?

    /// Nil when the answer holds something else than a PDF.
    init?(_ s: Segment) {
        // Where each version keeps its parts, 0 means it has none.
        let place: (data: Int, period: Int, created: Int, year: Int, number: Int, name: Int, receipt: Int)
        switch (s.name, s.version) {
        case ("HIEKP", 1): place = (1, 0, 0, 0, 0, 0, 2)
        case ("HIEKP", _): place = (1, 2, 3, 4, 5, 11, 12)
        case ("HIEKA", 5...): place = (6, 2, 3, 4, 5, 0, 15)
        default: place = (3, 2, 0, 0, 0, 0, 12)
        }
        func bytes(_ element: Int) -> Data { let v = s.value(element); return v.data ?? Wire.latin1(v.text) }
        var data = bytes(place.data)
        // Some banks send Base64, whatever their parameters say.
        if !StatementFile.isPDF(data), let plain = Data(base64Encoded: data, options: .ignoreUnknownCharacters) { data = plain }
        guard StatementFile.isPDF(data) else { return nil }
        pdf = data
        func day(_ element: Int, _ group: Int = 0) -> Date? { element == 0 ? nil : CardStatement.day(s.text(element, group)) }
        (from, to, created) = (day(place.period), day(place.period, 1), day(place.created))
        if place.year > 0 { (year, number) = (Int(s.text(place.year)).flatMap { $0 > 1990 ? $0 : nil }, Int(s.text(place.number))) }
        if place.name > 0 { name = s.text(place.name) }
        let proof = bytes(place.receipt)
        receipt = proof.isEmpty ? nil : proof
    }
}

/// What came out of fetching documents, besides the documents.
public struct DocumentReport: Equatable, Sendable {
    public var received = 0
    /// Answers without a PDF. The bank gets no confirmation for them.
    public var unreadable = 0
    public var unconfirmed = 0
    /// The bank wants another approval for more, so it stopped after one round.
    public var mayHaveMore = false
    /// What the bank said, only after asking although the account does not list the order.
    public var answers: [String] = []
}
