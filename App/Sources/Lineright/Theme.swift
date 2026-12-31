import AppKit
import LinerightCore
import SwiftUI

/// Design tokens (../DESIGN.md): colour, underline shape, spacing and radii.
enum Theme {
    private static func adaptive(_ v: Palette.Values) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                    .accessibilityHighContrastDarkAqua])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            // macOS only reports the high-contrast appearances while the setting is on: ask for it directly.
            let rgb = increaseContrast ? (isDark ? v.contrastDark : v.contrastLight) : (isDark ? v.dark : v.light)
            func channel(_ shift: Int) -> CGFloat { CGFloat((rgb >> shift) & 255) / 255 }
            return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        }
    }

    private static let colors = Dictionary(uniqueKeysWithValues: Palette.allCases.map { ($0, adaptive($0.values)) })

    static func nsColor(_ token: Palette) -> NSColor { colors[token]! }

    static func color(_ kind: IssueKind) -> NSColor { nsColor(kind.token) }

    /// Confirmation only, never an issue category.
    static let success = nsColor(.action)
    static let indicatorHalo = adaptive(.init(light: 0xFFFFFF, dark: 0x000000, contrastLight: 0xFFFFFF, contrastDark: 0x000000))

    /// Fill alpha shared by the word highlight and the fix flash.
    static let fillAlpha: CGFloat = 0.15

    enum Motion {
        static let enter: TimeInterval = 0.18
        static let exit: TimeInterval = 0.10
        static let underlineIn: TimeInterval = 0.15
        static let flash: TimeInterval = 0.4
        /// Colour change of a filter or button that becomes the chosen one.
        static let select: TimeInterval = 0.25
        /// Ease-out (expo-like) for the fix flash.
        static var flashCurve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1) }
    }

    static func swiftColor(_ kind: IssueKind) -> Color { Color(nsColor: color(kind)) }

    enum Space {
        static let small: CGFloat = 4
        static let medium: CGFloat = 8
        static let large: CGFloat = 12
        static let card: CGFloat = 16
    }

    enum Radius {
        static let outer: CGFloat = 12
        static let inner: CGFloat = 6
        static let mark: CGFloat = 4
        static let control: CGFloat = 8
        /// The card's coloured frame: `outer` plus `frameWidth`, so the corners stay concentric.
        static let frame: CGFloat = 18
        /// The review widget.
        static let glass: CGFloat = 16
    }

    /// The card's width fits its content between these two.
    static let popupMinWidth: CGFloat = 240
    static let popupWidth: CGFloat = 332
    /// The band in the kind's colour around the card.
    static let frameWidth: CGFloat = 6
    static let controlHeight: CGFloat = 28
    static let minHitHeight: CGFloat = 22

    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

extension IssueKind {
    /// Label and underline.
    var token: Palette {
        switch self {
        case .spelling: return .spelling
        case .grammar: return .grammar
        case .style: return .style
        }
    }

    /// Behind the label, on filters.
    var tintToken: Palette {
        switch self {
        case .spelling: return .spellingTint
        case .grammar: return .grammarTint
        case .style: return .styleTint
        }
    }

    /// The card's frame. Decorative: the label says the same in words.
    var frameToken: Palette {
        switch self {
        case .spelling: return .spellingFrame
        case .grammar: return .grammarFrame
        case .style: return .styleFrame
        }
    }
}

extension Color {
    init(_ token: Palette) { self.init(nsColor: Theme.nsColor(token)) }
}

// MARK: - Underline

extension Theme {
    /// Straight rounded bars. Kinds differ by colour and by pattern: spelling solid, grammar dashed,
    /// style dotted, so meaning never rests on colour alone.
    enum Underline {
        /// Bar thickness in points. Increase Contrast: thicker (colours also switch to their
        /// high-contrast variants through the drawing appearance).
        static var width: CGFloat { Theme.increaseContrast ? 3.0 : 2.5 }
        /// Opaque separator even when the editor uses the opposite appearance.
        static let halo: CGFloat = 1
        /// Gap between the text's line rect and the bar's centre.
        static let offset: CGFloat = 1.5
        /// Supplementary tint; the thicker bar remains when transparency is reduced.
        static let activeFillAlpha: CGFloat = 0.18

        /// `CAShapeLayer.lineDashPattern` for a kind, or nil for a solid bar. Dots are zero-length
        /// dashes drawn with a round cap, so their diameter is the bar width.
        static func dashPattern(_ kind: IssueKind, width: CGFloat) -> [NSNumber]? {
            switch kind {
            case .spelling: return nil
            case .grammar: return [NSNumber(value: Double(width * 2.4)), NSNumber(value: Double(width * 1.6))]
            case .style: return [0.01, NSNumber(value: Double(width * 1.9))]
            }
        }
    }
}
