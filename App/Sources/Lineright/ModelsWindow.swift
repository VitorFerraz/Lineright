import AppKit
import LinerightCore
import SwiftUI

@MainActor
final class ModelsWindow {
    private let model = ModelsState()
    private lazy var window: NSWindow = {
        let w = NSWindow(contentViewController: NSHostingController(rootView: ModelsView(model: model)))
        w.title = L("AI Models", "Modelos de IA")
        w.styleMask = [.titled, .closable]
        w.titlebarAppearsTransparent = true
        w.backgroundColor = Theme.nsColor(.surfacePanel)
        w.isReleasedWhenClosed = false
        return w
    }()

    func show() {
        model.refresh()
        NSApp.activate()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class ModelsState: ObservableObject {
    let store = ModelStore()
    private let activeKey = "activeWritingModel"
    private var job: Task<Void, Never>?
    private var retrySource: URL?
    @Published var installed = false
    @Published var active = false
    @Published var operation: String?
    @Published var transferred: Int64?
    @Published var error: String?

    func refresh() {
        guard job == nil else { return }
        installed = store.installed
        active = store.complete && UserDefaults.standard.string(forKey: activeKey) == ModelStore.revision
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("Import", "Importar")
        if panel.runModal() == .OK, let url = panel.url { install(from: url) }
    }

    func install(from source: URL? = nil) {
        guard job == nil else { return }
        retrySource = source
        error = nil
        operation = source == nil ? L("Downloading", "Baixando") : L("Importing", "Importando")
        transferred = 0
        job = Task { [self] in
            do {
                try await store.install(from: source) { [weak self] event in
                    Task { @MainActor in
                        guard let self, self.transferred != nil else { return }
                        switch event {
                        case .transferring(let bytes): self.transferred = max(self.transferred ?? 0, bytes)
                        case .verifying:
                            self.transferred = nil
                            self.operation = L("Verifying files", "Verificando arquivos")
                        }
                    }
                }
                retrySource = nil
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            finish()
        }
    }

    func retry() { install(from: retrySource) }
    func cancel() { job?.cancel() }

    private func finish() {
        job = nil
        operation = nil
        transferred = nil
        refresh()
    }

    func deactivate() {
        UserDefaults.standard.removeObject(forKey: activeKey)
        active = false
        error = nil
        NotificationCenter.default.post(name: .writingModelChanged, object: nil)
    }

    func activate() {
        guard job == nil else { return }
        error = nil
        operation = L("Checking files and running a sample", "Verificando arquivos e testando o modelo")
        job = Task {
            do {
                try await store.verifyInstalled()
                try await Self.runSample(store.directory)
                UserDefaults.standard.set(ModelStore.revision, forKey: activeKey)
                NotificationCenter.default.post(name: .writingModelChanged, object: nil)
            } catch {
                self.error = error.localizedDescription
            }
            finish()
        }
    }

    nonisolated private static func runSample(_ directory: URL) async throws {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "WritingModel") else {
            throw CocoaError(.executableNotLoadable)
        }
        let process = Process()
        process.executableURL = helper
        process.arguments = [directory.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { task in
                if task.terminationStatus == 0 { continuation.resume() }
                else { continuation.resume(throwing: CocoaError(.executableRuntimeMismatch)) }
            }
            do { try process.run() }
            catch { continuation.resume(throwing: error) }
        }
    }

    func remove() {
        do {
            try FileManager.default.trashItem(at: store.directory, resultingItemURL: nil)
            deactivate()
            refresh()
        } catch { self.error = error.localizedDescription }
    }
}

struct ModelsView: View {
    @ObservedObject var model: ModelsState
    @State private var confirmRemoval = false
    @State private var beats = 0
    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: Theme.Space.medium) {
                IconView(.penLine, size: 24, accent: .brandMark, playsOnAppear: true)
                Text(L("On-device rewriting", "Reescrita local")).font(.title3.weight(.semibold))
            }
            Text(L("This optional model rewrites text offline. Select text and press Control-Option-R to try it. You choose which changes to apply. LanguageTool checks work without AI.",
                   "Este modelo opcional reescreve textos offline. Selecione um trecho e pressione Control-Option-R para testar. Você escolhe quais alterações aplicar. O LanguageTool funciona sem IA."))
                .foregroundStyle(Color(.muted))
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                HStack(spacing: Theme.Space.large) {
                    IconView(.cpu, size: 24, accent: .brandMark, trigger: beats)
                        .onChange(of: model.active) { _, active in if active { beats += 1 } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gemma 3 4B").font(.headline)
                        Text(L("English and Brazilian Portuguese · 4-bit", "Inglês e português do Brasil · 4 bits"))
                            .font(.callout).foregroundStyle(Color(.muted))
                    }
                    Spacer()
                    Text(size(model.store.total)).monospacedDigit()
                }
                #if arch(arm64)
                if let operation = model.operation { progress(operation) } else { choices }
                if let error = model.error {
                    HStack(spacing: Theme.Space.large) {
                        HStack(alignment: .top, spacing: Theme.Space.small + 2) {
                            IconView(.triangleExclamationPoint, playsOnAppear: true)
                            Text(error).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Color(.spelling))
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 0)
                        if !model.installed {
                            Button(L("Retry", "Tentar novamente")) { model.retry() }
                                .buttonStyle(CardButtonStyle(role: .secondary)).fixedSize()
                        }
                    }
                }
                #else
                Text(L("Local inference requires Apple silicon.", "A reescrita local requer um Mac com chip da Apple."))
                #endif
            }
            .modifier(RowSurface())
            Text(LocalizedStringKey(L("Optional download from Hugging Face. [Gemma terms](https://ai.google.dev/gemma/terms)",
                                      "Download opcional pelo Hugging Face. [Termos do Gemma](https://ai.google.dev/gemma/terms)")))
                .font(.callout).foregroundStyle(Color(.muted)).tint(Color(.brandMark))
        }
        .foregroundStyle(Color(.ink))
        .fixedSize(horizontal: false, vertical: true)
        .padding(20).frame(width: 480)
        .alert(L("Move Gemma 3 4B to Trash?", "Mover Gemma 3 4B para o Lixo?"), isPresented: $confirmRemoval) {
            Button(L("Move to Trash", "Mover para o Lixo"), role: .destructive) { model.remove() }
            Button(L("Cancel", "Cancelar"), role: .cancel) {}
        } message: {
            Text(L("Only Lineright’s copy will be removed. LanguageTool will keep working.",
                   "Apenas a cópia do Lineright será removida. O LanguageTool continuará funcionando."))
        }
    }

    @ViewBuilder private func progress(_ operation: String) -> some View {
        if let bytes = model.transferred {
            ProgressView(value: Double(bytes), total: Double(model.store.total))
                .progressViewStyle(BarProgressStyle())
                .accessibilityLabel(operation)
            HStack {
                Text("\(operation) · \(size(bytes)) \(L("of", "de")) \(size(model.store.total))")
                    .font(.callout).monospacedDigit().foregroundStyle(Color(.muted))
                Spacer()
                Button(L("Cancel", "Cancelar")) { model.cancel() }.buttonStyle(CardButtonStyle(role: .secondary))
            }
        } else {
            HStack(spacing: Theme.Space.medium) {
                IconView(.scanText, size: 24, accent: .brandMark, waiting: true)
                Text(operation)
            }
        }
    }

    @ViewBuilder private var choices: some View {
        HStack(spacing: Theme.Space.medium) {
            if model.installed {
                if model.active {
                    HStack(spacing: Theme.Space.small + 2) {
                        IconView(.circleCheck, playsOnAppear: true)
                        Text(L("Active", "Ativo")).font(.headline)
                    }.foregroundStyle(Color(.action))
                } else {
                    Text(L("Installed", "Instalado")).foregroundStyle(Color(.muted))
                }
                Spacer()
                IconButton(title: L("Remove", "Remover"), icon: .trash2, playsOnHover: true) { confirmRemoval = true }
                    .buttonStyle(CardButtonStyle(role: .danger)).help(L("Move model to Trash", "Mover modelo para o Lixo"))
                Button(model.active ? L("Deactivate", "Desativar") : L("Activate", "Ativar")) {
                    if model.active { model.deactivate() } else { model.activate() }
                }
                .buttonStyle(CardButtonStyle(role: model.active ? .secondary : .action))
            } else {
                IconButton(title: L("Import Folder…", "Importar pasta…"), icon: .folderInput, playsOnHover: true) { model.chooseFolder() }
                    .buttonStyle(CardButtonStyle(role: .secondary))
                Spacer(minLength: 0)
                IconButton(title: L("Download", "Baixar"), icon: .download, playsOnHover: true) { model.install() }
                    .buttonStyle(CardButtonStyle(role: .action))
            }
        }
        .lineLimit(1)
    }
}

extension Notification.Name {
    static let writingModelChanged = Notification.Name("Lineright.writingModelChanged")
}
