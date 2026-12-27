// App Store pictures: a headline above each device, on the stairs of the logo.
//   swift tools/store-images.swift <folder with iphone/, ipad/, mac/> <output folder>
// The raw pictures come from ios/store-shots.sh and tools/snap.sh, see CLAUDE.md.
import AppKit
import CoreText

let raw = CommandLine.arguments[1], out = CommandLine.arguments[2]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int) -> CGColor { CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, 1])! }

struct Device {
    let folder: String, name: String, width: CGFloat, height: CGFloat
    /// The picture of the device: its width, its top edge, its corners, and the dark frame around it.
    let shot: CGFloat, top: CGFloat, corner: CGFloat, frame: CGFloat, text: CGFloat, lines: Int
    let pages: [(file: String, title: String)]
}
let common = [("overview-light", "Alle Konten\nauf einen Blick"), ("bookings-light", "Jeder Umsatz findet\nseine Kategorie"), ("plan-light", "Du siehst, was\nübrig bleibt"),
              ("reports-light", "Wofür du dein\nGeld ausgibst"), ("cards-light", "Kreditkarten mit\nLimit und Abbuchung")]
let devices = [
    Device(folder: "iphone", name: "iPhone 6,9 Zoll", width: 1320, height: 2868, shot: 1080, top: 620, corner: 150, frame: 22, text: 112, lines: 2,
           pages: common + [("loans-light", "Kredite bis zur\nletzten Rate"), ("overview-dark", "Hell oder dunkel,\nwie du magst")]),
    Device(folder: "ipad", name: "iPad 13 Zoll", width: 2064, height: 2752, shot: 1700, top: 560, corner: 56, frame: 30, text: 124, lines: 2,
           pages: common + [("overview-dark", "Hell oder dunkel,\nwie du magst")]),
    Device(folder: "mac", name: "Mac", width: 2560, height: 1600, shot: 2080, top: 290, corner: 0, frame: 0, text: 100, lines: 1,
           pages: common + [("overview-dark", "Hell oder dunkel,\nwie du magst")]),
]

let fontURL = URL(fileURLWithPath: "website/fonts/PlusJakartaSans.ttf")
let base = (CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as! [CTFontDescriptor])[0]
func font(_ size: CGFloat) -> CTFont {
    let bold = CTFontDescriptorCreateCopyWithVariation(base, 0x77676874 as CFNumber, 800) // 'wght'
    return CTFontCreateWithFontDescriptor(bold, size, nil)
}

for d in devices {
    let folder = "\(out)/\(d.name)"
    try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    for (index, page) in d.pages.enumerated() {
        // No alpha channel: Apple refuses pictures with one.
        let c = CGContext(data: nil, width: Int(d.width), height: Int(d.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high
        c.setFillColor(color(0x083D30)); c.fill(CGRect(x: 0, y: 0, width: d.width, height: d.height))
        // One staircase climbs through all pictures of a device.
        let count = CGFloat(d.pages.count), half = d.width / 2, rise = d.height * 0.9 / (count * 2)
        c.saveGState(); c.translateBy(x: -CGFloat(index) * d.width, y: 0)
        c.setStrokeColor(color(0x0D5341)); c.setLineWidth(min(d.width, d.height) * 0.2); c.setLineCap(.round); c.setLineJoin(.round)
        var x = -half, y = d.height * 0.12
        c.move(to: CGPoint(x: x, y: y))
        for _ in 0..<(Int(count) * 2 + 2) { x += half; c.addLine(to: CGPoint(x: x, y: y)); y += rise; c.addLine(to: CGPoint(x: x, y: y)) }
        c.strokePath(); c.restoreGState()

        let words = d.lines == 1 ? [page.title.replacingOccurrences(of: "\n", with: " ")] : page.title.components(separatedBy: "\n")
        let step = d.text * 1.14, block = step * CGFloat(words.count)
        var line = d.height - (d.top - d.frame - block) / 2 - d.text * 0.92
        for text in words {
            let run = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .init(kCTFontAttributeName as String): font(d.text), .init(kCTForegroundColorAttributeName as String): color(0xFFFFFF), .init(kCTKernAttributeName as String): -d.text * 0.026]))
            let width = CTLineGetTypographicBounds(run, nil, nil, nil)
            c.textPosition = CGPoint(x: (d.width - width) / 2, y: line); CTLineDraw(run, c)
            line -= step
        }

        let picture = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "\(raw)/\(d.folder)/\(page.file).png")))!.cgImage!
        let height = d.shot * CGFloat(picture.height) / CGFloat(picture.width)
        let box = CGRect(x: (d.width - d.shot) / 2, y: d.height - d.top - height, width: d.shot, height: height)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -30), blur: 90, color: CGColor(colorSpace: space, components: [0, 0.06, 0.04, 0.7])!)
        if d.frame > 0 {
            c.setFillColor(color(0x0A1311))
            c.addPath(CGPath(roundedRect: box.insetBy(dx: -d.frame, dy: -d.frame), cornerWidth: d.corner + d.frame, cornerHeight: d.corner + d.frame, transform: nil)); c.fillPath()
            c.restoreGState(); c.saveGState()
            c.addPath(CGPath(roundedRect: box, cornerWidth: d.corner, cornerHeight: d.corner, transform: nil)); c.clip()
        }
        c.draw(picture, in: box); c.restoreGState()
        let title = page.title.replacingOccurrences(of: "\n", with: " ")
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: "\(folder)/\(index + 1) \(title).png"))
    }
}
