import Compression
import Foundation

/// Reads the files in a zip archive. Excel files and bundled camt files are zips.
struct Zip {
    private struct Entry { let start: Int, packed: Int, size: Int, method: Int }
    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]
    /// Nothing a person exports is larger. Stops files that unpack to gigabytes.
    private static let limit = 300_000_000

    var names: [String] { entries.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard bytes.count >= 22 else { return nil }
        // The table of contents is at the end, before an optional comment.
        var end = bytes.count - 22
        while end >= max(0, bytes.count - 65_557), number(end, 4) != 0x0605_4B50 { end -= 1 }
        guard end >= 0, number(end, 4) == 0x0605_4B50, let count = number(end + 10, 2), var at = number(end + 16, 4) else { return nil }
        for _ in 0..<count {
            guard number(at, 4) == 0x0201_4B50, let method = number(at + 10, 2), let packed = number(at + 20, 4), let size = number(at + 24, 4),
                  let nameLength = number(at + 28, 2), let extra = number(at + 30, 2), let comment = number(at + 32, 2), let start = number(at + 42, 4),
                  at + 46 + nameLength <= bytes.count else { return nil }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(start: start, packed: packed, size: size, method: method)
            at += 46 + nameLength + extra + comment
        }
    }

    func file(_ name: String) -> Data? {
        guard let e = entries[name], number(e.start, 4) == 0x0403_4B50, let nameLength = number(e.start + 26, 2), let extra = number(e.start + 28, 2),
              e.size <= Self.limit else { return nil }
        let from = e.start + 30 + nameLength + extra
        guard from + e.packed <= bytes.count else { return nil }
        let packed = bytes[from..<(from + e.packed)]
        if e.method == 0 { return Data(packed) }
        guard e.method == 8 else { return nil }
        guard e.size > 0 else { return Data() }
        var out = Data(count: e.size)
        let written = out.withUnsafeMutableBytes { target in
            packed.withUnsafeBufferPointer { source in
                compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, e.size, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == e.size ? out : nil
    }

    private func number(_ at: Int, _ length: Int) -> Int? {
        guard at >= 0, at + length <= bytes.count else { return nil }
        return (0..<length).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }
}
