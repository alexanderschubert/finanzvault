import FinanzVaultKit
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

// What differs between Mac, iPhone, and iPad, in one place.

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

extension Image {
    init(platform image: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

enum ThisDevice {
    #if os(macOS)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// "diesem Mac", as in "auf diesem Mac".
    static var name: String {
        #if os(macOS)
        loc("diesem Mac")
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? loc("diesem iPad") : loc("diesem iPhone")
        #endif
    }

    /// "dieses Macs", as in "im Schlüsselbund dieses Macs".
    static var owner: String {
        #if os(macOS)
        loc("dieses Macs")
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? loc("dieses iPads") : loc("dieses iPhones")
        #endif
    }

    /// Touch ID on the Mac, Face ID on most iPhones.
    static var biometry: (name: String, symbol: String) {
        #if os(macOS)
        return ("Touch ID", "touchid")
        #else
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .touchID ? ("Touch ID", "touchid") : ("Face ID", "faceid")
        #endif
    }
}

/// Files the iPhone asks for with a picker. The Mac uses its panels.
enum FileWish { case backup, join }

/// The encrypted file, for saving a backup.
struct VaultFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension EnvironmentValues {
    /// True on iPhone and in a small iPad window: things stand below each other.
    @Entry var isNarrow = false
}

/// Side by side, or below each other where there is little room.
struct Flex<Content: View>: View {
    @Environment(\.isNarrow) private var narrow
    var vertical: VerticalAlignment = .center
    var spacing: CGFloat = Space.lg
    /// Space between the lines when narrow.
    var lines: CGFloat = Space.md
    @ViewBuilder var content: Content

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: lines)) : AnyLayout(HStackLayout(alignment: vertical, spacing: spacing))
        layout { content }
    }
}

/// Long sheets scroll on the iPhone. On the Mac they are as tall as their content.
struct PhoneScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        #if os(macOS)
        content
        #else
        ScrollView { content }
        #endif
    }
}

/// A text field in a form. The iPhone shows no labels by itself.
struct Field: View {
    let title: String
    @Binding var text: String
    var prompt: Text?

    private static let codes: Set<String> = ["IBAN", loc("Bankleitzahl"), loc("FinTS-Adresse"), loc("Anmeldename"), loc("Registrierungsnummer"), "TAN"]

    init(_ title: String, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        #if os(macOS)
        TextField(title, text: $text, prompt: prompt)
        #else
        LabeledContent(title) {
            TextField(title, text: $text, prompt: prompt).multilineTextAlignment(.trailing)
                .keyboardType(title.contains("€") || title.contains("%") ? .numbersAndPunctuation : title == loc("Bankleitzahl") ? .numberPad : title == loc("FinTS-Adresse") ? .URL : .default)
                // Codes and names of an access are no words to correct.
                .autocorrectionDisabled(Self.codes.contains(title))
                .textInputAutocapitalization(Self.codes.contains(title) ? (title == "IBAN" ? .characters : .never) : nil)
        }
        #endif
    }
}

extension View {
    /// Sheets have a fixed width on the Mac and fill the sheet elsewhere.
    @ViewBuilder
    func sheetWidth(_ width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: Space.text(width))
        #else
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #endif
    }

    /// A list inside a sheet: a fixed height on the Mac, the free room elsewhere.
    @ViewBuilder
    func sheetList(_ height: CGFloat) -> some View {
        #if os(macOS)
        frame(height: height)
        #else
        frame(maxHeight: .infinity).listStyle(.plain)
        #endif
    }

    /// The button that goes on: Return on the Mac, filled with color elsewhere.
    @ViewBuilder
    func mainButton() -> some View {
        #if os(macOS)
        keyboardShortcut(.defaultAction)
        #else
        keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
        #endif
    }

    /// Name and symbol in the toolbar of the Mac, only the symbol where there is little room.
    @ViewBuilder
    func toolLabel() -> some View {
        #if os(macOS)
        labelStyle(.titleAndIcon)
        #else
        labelStyle(.iconOnly)
        #endif
    }

    /// Two choices side by side on the Mac, a menu elsewhere.
    @ViewBuilder
    func twoChoices() -> some View {
        #if os(macOS)
        pickerStyle(.radioGroup).horizontalRadioGroupLayout()
        #else
        self
        #endif
    }

    @ViewBuilder
    func linkButton() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }

    /// The Delete key on a list. Touch devices swipe instead.
    @ViewBuilder
    func onDelete(perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onDeleteCommand(perform: action)
        #else
        self
        #endif
    }
}
