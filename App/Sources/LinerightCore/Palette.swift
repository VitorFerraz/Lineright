/// Colour tokens of the design system (../DESIGN.md), as plain sRGB data so contrast is tested.
/// `Theme` turns them into adaptive colours.
public enum Palette: CaseIterable {
    case brand
    case onBrand
    case brandMark
    case header
    case selected
    case onSelected
    case action
    case actionHover
    case onAction
    case fixedBg
    case fixedFg
    case surfaceCard
    case surfacePanel
    case ink
    case muted
    case line
    case controlLine
    case focus
    case spelling
    case spellingTint
    case spellingFrame
    case grammar
    case grammarTint
    case grammarFrame
    case style
    case styleTint
    case styleFrame

    public struct Values: Sendable {
        public let light, dark, contrastLight, contrastDark: UInt32

        public init(light: UInt32, dark: UInt32, contrastLight: UInt32, contrastDark: UInt32) {
            self.light = light; self.dark = dark
            self.contrastLight = contrastLight; self.contrastDark = contrastDark
        }
    }

    public var values: Values {
        switch self {
        case .brand: return .init(light: 0x3853AB, dark: 0x2E3F72, contrastLight: 0x2440B8, contrastDark: 0x16286B)
        case .onBrand: return .init(light: 0xFFFFFF, dark: 0xFFFFFF, contrastLight: 0xFFFFFF, contrastDark: 0xFFFFFF)
        case .brandMark: return .init(light: 0x3853AB, dark: 0xA4BCFB, contrastLight: 0x2440B8, contrastDark: 0xB9C9FF)
        case .header: return .init(light: 0xE5EDFF, dark: 0x1D2640, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .selected: return .init(light: 0xFFFFFF, dark: 0x2D3B62, contrastLight: 0x2440B8, contrastDark: 0xB9C9FF)
        case .onSelected: return .init(light: 0x2C449B, dark: 0xDFE8FC, contrastLight: 0xFFFFFF, contrastDark: 0x000000)
        case .action: return .init(light: 0x0B7552, dark: 0x87D0AD, contrastLight: 0x006343, contrastDark: 0x62D8A6)
        case .actionHover: return .init(light: 0x005F41, dark: 0xA0E2C2, contrastLight: 0x00402B, contrastDark: 0xA5F0CE)
        case .onAction: return .init(light: 0xFFFFFF, dark: 0x0C1F17, contrastLight: 0xFFFFFF, contrastDark: 0x000000)
        case .fixedBg: return .init(light: 0xD0F6E2, dark: 0x183E2E, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .fixedFg: return .init(light: 0x005F41, dark: 0xA4E5C5, contrastLight: 0x006344, contrastDark: 0x7AE3B4)
        case .surfaceCard: return .init(light: 0xFFFFFF, dark: 0x1F2129, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .surfacePanel: return .init(light: 0xFAF7F2, dark: 0x15171D, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .ink: return .init(light: 0x222630, dark: 0xEEEBE5, contrastLight: 0x000000, contrastDark: 0xFFFFFF)
        case .muted: return .init(light: 0x5E636F, dark: 0xAAAEB8, contrastLight: 0x505869, contrastDark: 0xA8B1C5)
        case .line: return .init(light: 0xE7E2DA, dark: 0x35383F, contrastLight: 0x5A6275, contrastDark: 0x8E98AE)
        case .controlLine: return .init(light: 0x818693, dark: 0x70747F, contrastLight: 0x3A4152, contrastDark: 0xB9C2D6)
        case .focus: return .init(light: 0x3853AB, dark: 0xA4BCFB, contrastLight: 0x2440B8, contrastDark: 0xB9C9FF)
        case .spelling: return .init(light: 0x9C3B44, dark: 0xF9A2A4, contrastLight: 0x6E0022, contrastDark: 0xF2808D)
        case .spellingTint: return .init(light: 0xFEEBEB, dark: 0x462627, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .spellingFrame: return .init(light: 0xFECACA, dark: 0x793F41, contrastLight: 0x6E0022, contrastDark: 0xF2808D)
        case .grammar: return .init(light: 0x835A12, dark: 0xDBB784, contrastLight: 0x745000, contrastDark: 0xFFCF7D)
        case .grammarTint: return .init(light: 0xFAEEDF, dark: 0x3B2E1A, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .grammarFrame: return .init(light: 0xEED5B2, dark: 0x664E2A, contrastLight: 0x745000, contrastDark: 0xFFCF7D)
        case .style: return .init(light: 0x6D4E96, dark: 0xC8B0F0, contrastLight: 0x7530AE, contrastDark: 0xD1A8FF)
        case .styleTint: return .init(light: 0xF3ECFF, dark: 0x342B43, contrastLight: 0xFFFFFF, contrastDark: 0x0B0E16)
        case .styleFrame: return .init(light: 0xE0D0FD, dark: 0x5A4973, contrastLight: 0x7530AE, contrastDark: 0xD1A8FF)
        }
    }
}
