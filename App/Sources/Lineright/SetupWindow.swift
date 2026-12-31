import AppKit
import LinerightCore
import SwiftUI

/// "Set Up Lineright": Accessibility and LanguageTool, each with its
/// status and one button. Opens on first launch and from the menu; closes itself the moment both
/// pass. While open it re-checks every 2 s.
final class SetupWindow {
    /// Asks for Accessibility in context (system prompt + Privacy settings).
    var onAllowAccessibility: (() -> Void)?
    /// Pings LanguageTool; the answer comes back through `update`.
    var onCheckLanguageTool: (() -> Void)?

    private let model = SetupModel()
    private var window: NSWindow?
    private var timer: Timer?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        let w = window ?? makeWindow()
        window = w
        refresh()
        NSApp.activate()
        w.center()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    /// New facts from the app (trust poll, LanguageTool ping).
    func update(trusted: Bool, languageTool: Bool?) {
        let old = model.state
        model.trusted = trusted
        model.languageTool = languageTool
        guard isVisible, SetupState.closesWindow(from: old, to: model.state) else { return }
        // Leave the two green rows on screen for a moment, then go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.model.state == .ready else { return }
            self.close()
        }
    }

    /// Goes through `update` so a grant seen here also closes the window.
    private func refresh() {
        update(trusted: AXIsProcessTrusted(), languageTool: model.languageTool)
        onCheckLanguageTool?()
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
    }

    private func makeWindow() -> NSWindow {
        let view = SetupView(model: model,
                             onAllow: { [weak self] in self?.onAllowAccessibility?() },
                             onDone: { [weak self] in self?.close() })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = L("Set Up Lineright", "Configurar Lineright")
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = Theme.nsColor(.surfacePanel)
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.level = .floating // an accessory app: keep it above the window that sent people here
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            self?.timer?.invalidate()
            self?.timer = nil
        }
        return w
    }
}

final class SetupModel: ObservableObject {
    @Published var trusted = AXIsProcessTrusted()
    @Published var languageTool: Bool?
    var state: SetupState { SetupState(trusted: trusted, languageTool: languageTool) }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    let onAllow: () -> Void
    let onDone: () -> Void
    @State private var copied = false

    static let startCommand = "brew services start languagetool"

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large + 4) {
            VStack(alignment: .leading, spacing: Theme.Space.small + 2) {
                Text(L("Set Up Lineright", "Configurar Lineright")).font(.title3.weight(.semibold))
                Text(L("LanguageTool is required for spelling and grammar. Checks run offline on this Mac. The AI model is optional and only needed for rewrites.",
                       "O LanguageTool é necessário para verificar ortografia e gramática. A revisão funciona offline neste Mac. O modelo de IA é opcional e serve apenas para reescritas."))
                    .foregroundStyle(Color(.muted))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: Theme.Space.medium) {
                row(ok: model.trusted, checking: false,
                    title: L("Accessibility", "Acessibilidade"),
                    detail: model.trusted
                        ? L("Lineright can read the active field and underline issues.", "O Lineright pode ler o campo ativo e sublinhar problemas.")
                        : L("Turn on Lineright in the list to let it read the active field and underline issues.",
                            "Ative o Lineright na lista para permitir que ele leia o campo ativo e sublinhe problemas.")) {
                    if model.trusted { ready(L("Allowed", "Permitido")) }
                    else { Button(L("Open Settings…", "Abrir Ajustes…"), action: onAllow).buttonStyle(CardButtonStyle(role: .action)) }
                }
                row(ok: model.languageTool == true, checking: model.languageTool == nil,
                    title: "LanguageTool",
                    detail: languageToolDetail) {
                    switch model.languageTool {
                    case true?: ready(L("Running", "Em execução"))
                    case nil: EmptyView()
                    case false?:
                        IconButton(title: copied ? L("Copied", "Copiado") : L("Copy Command", "Copiar comando"), icon: .copy) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.startCommand, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                        }
                        .buttonStyle(CardButtonStyle(role: .secondary))
                        .help(Self.startCommand)
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                tip(.keyboard, L("Press ⌃⌥G for a suggestion at the cursor or ⌃⌥R to review your writing.",
                                 "Use ⌃⌥G para ver uma sugestão no cursor ou ⌃⌥R para revisar o texto."))
                tip(.bookA, L("Add words to your personal dictionary to skip spelling alerts. Remove words from the menu bar.",
                              "Adicione palavras ao dicionário pessoal para evitar alertas de ortografia. Remova palavras pela barra de menus."))
                tip(.spellCheck, L("For duplicate underlines, turn off Check Spelling While Typing in that app’s Edit menu.",
                                   "Se houver sublinhados duplicados, desative a verificação ao digitar no menu Editar do app."))
            }

            HStack {
                Spacer()
                Button(L("Done", "Concluído"), action: onDone).keyboardShortcut(.defaultAction)
                    .buttonStyle(CardButtonStyle(role: model.state == .ready ? .action : .secondary))
            }
        }
        .padding(20)
        .padding(.top, 8)
        .frame(width: 460)
        .foregroundStyle(Color(.ink))
    }

    private var languageToolDetail: String {
        switch model.languageTool {
        case true?: return L("Ready to check text on this Mac.", "Pronto para revisar textos neste Mac.")
        case nil: return L("Checking…", "Verificando…")
        case false?: return L("Not running. If installed with Homebrew, paste the command in Terminal and press Return.",
                              "Não está em execução. Se instalou pelo Homebrew, cole o comando no Terminal e pressione Return.")
        }
    }

    /// One setup step: its state as an icon and in words, and the button that resolves it.
    private func row<Trailing: View>(ok: Bool, checking: Bool, title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        let icon: Icon = ok ? .circleCheck : checking ? .scanText : .circleExclamationPoint
        let state = ok ? L("Done", "Concluído") : checking ? L("Checking…", "Verificando…") : L("Needs attention", "Requer atenção")
        return HStack(alignment: .center, spacing: Theme.Space.large) {
            IconView(icon, size: 24, accent: ok ? .action : checking ? .brandMark : .grammar, waiting: checking, playsOnAppear: true)
                .id(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityLabel("\(title). \(state)")
                Text(detail).font(.callout).foregroundStyle(Color(.muted)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Space.medium)
            trailing().fixedSize()
        }
        .modifier(RowSurface())
        .accessibilityElement(children: .contain)
    }

    private func ready(_ text: String) -> some View {
        Text(text).font(.headline).foregroundStyle(Color(.action))
    }

    private func tip(_ icon: Icon, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.medium) {
            IconView(icon, size: 20, playsOnAppear: true)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
        .foregroundStyle(Color(.muted))
        .accessibilityElement(children: .combine)
    }
}
