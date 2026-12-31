import AppKit
import LinerightCore
import SwiftUI

/// "Set Up Lineright": Accessibility, the checker and the optional writing model, each with its status
/// and one button. Opens on first launch, when the checker is missing, and from the menu. While open it
/// re-checks every 2 s.
@MainActor
final class SetupWindow {
    /// Asks for Accessibility in context (system prompt + Privacy settings).
    var onAllowAccessibility: (() -> Void)?
    /// Pings the checker; the answer comes back through `update`.
    var onCheck: (() -> Void)?

    private let model: SetupModel
    private var window: NSWindow?
    private var timer: Timer?

    init(checker: CheckerInstaller, models: ModelsState) { model = SetupModel(installer: checker, models: models) }

    func show() {
        let w = window ?? makeWindow()
        window = w
        model.models.refresh()
        refresh()
        NSApp.activate()
        if !w.isVisible { w.center() }
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// New facts from the app (trust poll, checker state).
    func update(trusted: Bool, checker: Bool?, state: LanguageToolService.State) {
        model.trusted = trusted
        model.checker = checker
        model.checkerState = state
    }

    private func refresh() {
        model.trusted = AXIsProcessTrusted()
        onCheck?()
    }

    private func makeWindow() -> NSWindow {
        let view = SetupView(model: model, installer: model.installer, models: model.models,
                             onAllow: { [weak self] in self?.onAllowAccessibility?() },
                             onDone: { [weak self] in self?.window?.close() })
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
            MainActor.assumeIsolated {
                self?.timer?.invalidate()
                self?.timer = nil
            }
        }
        return w
    }
}

/// Downloads the checker. Lives as long as the app, so closing the window does not stop it.
@MainActor
final class CheckerInstaller: ObservableObject {
    let store: EngineStore
    var onInstalled: (() -> Void)?
    private var job: Task<Void, Never>?
    @Published private(set) var operation: String?
    @Published private(set) var transferred: Int64?
    @Published private(set) var error: String?

    init(store: EngineStore) { self.store = store }

    func install() {
        guard job == nil else { return }
        error = nil
        operation = L("Downloading", "Baixando")
        transferred = 0
        job = Task { [self] in
            do {
                try await store.install { [weak self] event in
                    Task { @MainActor in
                        guard let self, self.transferred != nil else { return }
                        switch event {
                        case .transferring(let bytes): self.transferred = max(self.transferred ?? 0, bytes)
                        case .verifying:
                            self.transferred = nil
                            self.operation = L("Verifying and unpacking", "Verificando e instalando")
                        }
                    }
                }
                Log.info("checker: installed \(EngineStore.version)")
                onInstalled?()
            } catch {
                Log.info("checker: install failed: \(error)")
                if !Task.isCancelled { self.error = downloadProblem(error) }
            }
            job = nil
            operation = nil
            transferred = nil
        }
    }

    func cancel() { job?.cancel() }
}

@MainActor
final class SetupModel: ObservableObject {
    let installer: CheckerInstaller
    let models: ModelsState
    @Published var trusted = AXIsProcessTrusted()
    @Published var checker: Bool?
    @Published var checkerState = LanguageToolService.State.looking
    var state: SetupState { SetupState(trusted: trusted, checker: checker) }

    init(installer: CheckerInstaller, models: ModelsState) {
        self.installer = installer
        self.models = models
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var installer: CheckerInstaller
    @ObservedObject var models: ModelsState
    let onAllow: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large + 4) {
            VStack(alignment: .leading, spacing: Theme.Space.small + 2) {
                Text(L("Set Up Lineright", "Configurar Lineright")).font(.title3.weight(.semibold))
                Text(L("Two steps to start, one more if you want rewrites. Your text is checked on this Mac and never leaves it.",
                       "Dois passos para começar e mais um se quiser reescritas. Seu texto é revisado neste Mac e nunca sai dele."))
                    .foregroundStyle(Color(.muted))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: Theme.Space.medium) {
                accessibility
                checker
                #if arch(arm64)
                rewriting
                #endif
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
        .frame(width: 480)
        .foregroundStyle(Color(.ink))
    }

    // MARK: steps

    private enum Step { case done, waiting, attention, optional }

    private var accessibility: some View {
        row(model.trusted ? .done : .attention, title: L("Accessibility", "Acessibilidade"),
            detail: model.trusted
                ? L("Lineright can read the active field and underline issues.", "O Lineright pode ler o campo ativo e sublinhar problemas.")
                : L("Turn on Lineright in the list to let it read the active field and underline issues.",
                    "Ative o Lineright na lista para permitir que ele leia o campo ativo e sublinhe problemas.")) {
            if model.trusted { ready(L("Allowed", "Permitido")) }
            else { Button(L("Open Settings…", "Abrir Ajustes…"), action: onAllow).buttonStyle(CardButtonStyle(role: .action)) }
        } below: {}
    }

    private var checker: some View {
        let missing = model.checkerState == .missing
        let step: Step = model.checker == true ? .done : installer.operation != nil || model.checker == nil ? .waiting : .attention
        return row(step, title: L("Checker", "Corretor"), detail: checkerDetail) {
            if model.checker == true { ready(L("Running", "Em execução")) }
            else if missing, installer.operation == nil, installer.error == nil {
                IconButton(title: L("Download", "Baixar"), icon: .download, playsOnHover: true, action: installer.install)
                    .buttonStyle(CardButtonStyle(role: .action))
            }
        } below: {
            if let operation = installer.operation {
                DownloadProgress(operation: operation, bytes: installer.transferred, total: installer.store.total, cancel: installer.cancel)
            } else if let error = installer.error, missing {
                DownloadProblem(text: error, retry: installer.install)
            }
        }
    }

    private var checkerDetail: String {
        if model.checker == true {
            return model.checkerState == .external
                ? L("Using the LanguageTool already running on this Mac.", "Usando o LanguageTool que já está em execução neste Mac.")
                : L("English and Portuguese, ready on this Mac.", "Inglês e português, pronto neste Mac.")
        }
        switch model.checkerState {
        case .missing: return L("LanguageTool, for spelling and grammar in English and Portuguese. \(fileSize(installer.store.total)), once.",
                                "LanguageTool, para ortografia e gramática em inglês e português. \(fileSize(installer.store.total)), uma única vez.")
        case .failed: return L("It keeps stopping. Lineright will try again in a moment.", "Ele está parando. O Lineright vai tentar de novo em instantes.")
        default: return L("Starting…", "Iniciando…")
        }
    }

    private var rewriting: some View {
        row(models.active ? .done : models.operation != nil ? .waiting : .optional,
            title: L("AI rewriting (optional)", "Reescrita com IA (opcional)"),
            detail: L("Gemma 3 4B rewrites a passage in another tone, on this Mac. \(fileSize(models.store.total)). By downloading you accept the [Gemma terms](https://ai.google.dev/gemma/terms).",
                      "O Gemma 3 4B reescreve um trecho em outro tom, neste Mac. \(fileSize(models.store.total)). Ao baixar, você aceita os [termos do Gemma](https://ai.google.dev/gemma/terms).")) {
            if models.active { ready(L("Active", "Ativo")) }
            else if models.operation == nil, models.error == nil {
                if models.installed {
                    Button(L("Activate", "Ativar"), action: models.activate).buttonStyle(CardButtonStyle(role: .secondary))
                } else {
                    IconButton(title: L("Download", "Baixar"), icon: .download, playsOnHover: true) { models.install() }
                        .buttonStyle(CardButtonStyle(role: .secondary))
                }
            }
        } below: {
            if let operation = models.operation {
                DownloadProgress(operation: operation, bytes: models.transferred, total: models.store.total, cancel: models.cancel)
            } else if let error = models.error {
                DownloadProblem(text: error, retry: models.installed ? models.activate : models.retry)
            }
        }
    }

    /// One setup step: its state as an icon and in words, the button that resolves it, and its download.
    private func row<Trailing: View, Below: View>(_ step: Step, title: String, detail: String,
                                                  @ViewBuilder trailing: () -> Trailing, @ViewBuilder below: () -> Below) -> some View {
        let icon: Icon, accent: Palette, state: String
        switch step {
        case .done: (icon, accent, state) = (.circleCheck, .action, L("Done", "Concluído"))
        case .waiting: (icon, accent, state) = (.scanText, .brandMark, L("In progress", "Em andamento"))
        case .attention: (icon, accent, state) = (.circleExclamationPoint, .grammar, L("Needs attention", "Requer atenção"))
        case .optional: (icon, accent, state) = (.penLine, .brandMark, L("Optional", "Opcional"))
        }
        return VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .center, spacing: Theme.Space.large) {
                IconView(icon, size: 24, accent: accent, waiting: step == .waiting, playsOnAppear: true)
                    .id(icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).accessibilityLabel("\(title). \(state)")
                    Text(LocalizedStringKey(detail)).font(.callout).foregroundStyle(Color(.muted)).tint(Color(.brandMark))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Space.medium)
                trailing().fixedSize()
            }
            below()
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
