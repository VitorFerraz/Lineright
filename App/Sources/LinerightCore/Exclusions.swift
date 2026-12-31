import Foundation

/// Which apps are checked.
public enum AppPolicy {
    /// Our own bundle id. Never checked.
    public static let ownBundleID = "io.github.vitorferraz.lineright"

    /// Off until the user turns them on from the menu. An app is here for one of three reasons: what
    /// people type in it is commands or code, not prose; it holds secrets; or its text fields are
    /// names, filters and settings.
    public static let disabledByDefault: Set<String> = [
        // Commands: terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "io.alacritty", "com.github.wez.wezterm",
        // Code: IDEs and editors
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "dev.zed.Zed", "com.sublimetext.4", "com.panic.Nova", "com.apple.ScriptEditor2",
        // Secrets: password managers and system sign-in
        "com.apple.keychainaccess", "com.apple.Passwords", "com.agilebits.onepassword7", "com.1password.1password",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "org.keepassxc.keepassxc",
        "com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
        // Names, filters and settings: system tools
        "com.apple.systempreferences", "com.apple.finder", "com.apple.ActivityMonitor",
        "com.apple.DiskUtility", "com.apple.Console",
    ]

    /// Prefix matches (all JetBrains IDEs).
    public static let disabledPrefixes = ["com.jetbrains."]

    public static func isDisabledByDefault(_ bundleID: String) -> Bool {
        disabledByDefault.contains(bundleID) || disabledPrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// `overrides` holds the user's per-app choices (bundle id → enabled) and wins over the default list.
    public static func isEnabled(bundleID: String?, overrides: [String: Bool]) -> Bool {
        guard let id = bundleID, !id.isEmpty else { return false }
        if id == ownBundleID { return false }
        if let o = overrides[id] { return o }
        return !isDisabledByDefault(id)
    }
}

/// Which focused elements are checked.
public enum FieldPolicy {
    /// Single-line fields hold prose too: subjects, titles, chat inputs.
    /// Flip to `false` to skip every `AXTextField`.
    public static let checkSingleLineFields = true

    public static let secureSubrole = "AXSecureTextField"

    /// Never read: passwords and search boxes.
    public static let blockedSubroles: Set<String> = [secureSubrole, "AXSearchField"]

    /// Run on each normalized name of the field (see `normalized`), in English and Portuguese.
    /// Secrets and personal numbers, also when numbered ("password1").
    static let sensitiveNamePattern = #"\b(passwords?|passwd|pwd|passcode|passphrase|secret|token|(api|access|private|secret) key|apikey|ssn|(credit )?card number|credit card|cvv|cvc|pin|otp|(one time|verification|security|2fa|recovery|backup|auth(entication)?) (code|phrase|key)|seed phrase|senhas?|frase (secreta|de recuperacao)|chave (secreta|privada|de api|de acesso)|codigo (de )?(verificacao|seguranca|acesso|autenticacao|confirmacao)|(numero do )?cartao de credito|numero do cartao|cpf|cnpj)\d*\b"#
    /// Searches, sign-in, addresses, paths and filters. Short words count only as the whole name:
    /// "E-mail" is an address, "Email body" is prose.
    static let utilityNamePattern = #"\b(search|log ?in|sign ?(in|up)|username|e ?mail address|buscar?|pesquisar?|nome de usuario|endereco de e ?mail)\b|^((your|seu) )?(e ?mail|user( name)?|usuario|url|path|caminho|filter|filtrar|filtro)$|^(filter|filtrar) (files|arquivos)$"#

    /// "newPassword", "API_KEY" and "Código de segurança" become "new password", "api key" and
    /// "codigo de seguranca". Digits stay attached to letters, so "2FA" stays one word.
    static func normalized(_ name: String) -> String {
        name.replacingOccurrences(of: #"(?<=\p{Ll})(?=\p{Lu})|(?<=\p{Lu})(?=\p{Lu}\p{Ll})"#, with: " ", options: .regularExpression)
            .folding(options: .diacriticInsensitive, locale: nil)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func isBlockedName(_ name: String) -> Bool {
        let name = normalized(name)
        return [sensitiveNamePattern, utilityNamePattern].contains { name.range(of: $0, options: .regularExpression) != nil }
    }

    /// A browser's own fields (address bar, find bar) sit outside the page. They hold URLs and searches.
    public static func isBrowserOwnField(isBrowser: Bool, isWeb: Bool) -> Bool { isBrowser && !isWeb }

    public static func isEligible(role: String?, subrole: String?, names: [String] = []) -> Bool {
        if let s = subrole, blockedSubroles.contains(s) { return false }
        switch role {
        case "AXTextArea": break
        case "AXTextField": if !checkSingleLineFields { return false }
        default: return false
        }
        // One at a time: some patterns must match a whole name.
        return !names.contains(where: isBlockedName)
    }
}
