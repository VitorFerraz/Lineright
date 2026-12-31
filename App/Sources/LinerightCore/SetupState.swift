import Foundation

/// What the menu-bar icon and the setup window show.
public enum SetupState: Equatable, Sendable {
    /// Accessibility allowed and LanguageTool answering.
    case ready
    /// Accessibility allowed, LanguageTool not answered yet.
    case checking
    /// Accessibility missing or LanguageTool down.
    case needsSetup

    public init(trusted: Bool, languageTool: Bool?) {
        guard trusted else { self = .needsSetup; return }
        switch languageTool {
        case true?: self = .ready
        case false?: self = .needsSetup
        case nil: self = .checking
        }
    }

    /// The setup window closes itself only at the moment setup is finished, not when it is opened
    /// from the menu while everything already works.
    public static func closesWindow(from old: SetupState, to new: SetupState) -> Bool {
        old != .ready && new == .ready
    }
}
