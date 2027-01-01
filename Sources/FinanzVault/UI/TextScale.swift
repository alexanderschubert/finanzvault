import FinanzVaultKit
import SwiftUI

/// The size of all text in the app. macOS has no system setting that apps
/// follow, so people choose it in Settings > Appearance.
enum TextScale: String, CaseIterable, Identifiable {
    case small, medium, large, huge

    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: loc("Klein")
        case .medium: loc("Mittel")
        case .large: loc("Groß")
        case .huge: loc("Sehr groß")
        }
    }
    /// 1 is the size of Apple's own Mac apps.
    var factor: CGFloat {
        #if os(iOS)
        // The normal size of iPhone apps, times the text size of the device.
        let device = UIFontMetrics.default.scaledValue(for: 100) / 100
        let own: CGFloat = switch self { case .small: 0.9; case .medium: 1; case .large: 1.12; case .huge: 1.25 }
        return min(device, 1.6) * own
        #else
        return switch self {
        case .small: 1
        case .medium: 1.15
        case .large: 1.3
        case .huge: 1.5
        }
        #endif
    }
}

/// The text styles of macOS at the default size, in points.
enum AppText {
    case caption, callout, body, headline, title3, title2, title, largeTitle

    var points: CGFloat {
        #if os(iOS)
        switch self {
        case .caption: 12
        case .callout: 14
        case .body, .headline: 16
        case .title3: 18
        case .title2: 20
        case .title: 24
        case .largeTitle: 32
        }
        #else
        switch self {
        case .caption: 11
        case .callout: 12
        case .body, .headline: 13
        case .title3: 15
        case .title2: 17
        case .title: 20
        case .largeTitle: 26
        }
        #endif
    }
}

extension Font {
    /// Every text in the app uses this instead of the fixed macOS styles.
    static func app(_ style: AppText) -> Font {
        .system(size: (style.points * ThemeStore.shared.textScale.factor).rounded(), weight: style == .headline ? .semibold : .regular)
    }
}

extension Space {
    /// A width that holds text and grows with it, on the 4 pt grid.
    static func text(_ width: CGFloat) -> CGFloat { (width * AppText.body.points / 13 * ThemeStore.shared.textScale.factor / 4).rounded(.up) * 4 }
}
