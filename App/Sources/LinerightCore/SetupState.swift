import Foundation

/// What the menu-bar icon and the setup window show.
public enum SetupState: Equatable, Sendable {
    /// Accessibility allowed and the checker answering.
    case ready
    /// Accessibility allowed, the checker not answered yet.
    case checking
    /// Accessibility missing or the checker missing or down.
    case needsSetup

    public init(trusted: Bool, checker: Bool?) {
        guard trusted else { self = .needsSetup; return }
        switch checker {
        case true?: self = .ready
        case false?: self = .needsSetup
        case nil: self = .checking
        }
    }
}
