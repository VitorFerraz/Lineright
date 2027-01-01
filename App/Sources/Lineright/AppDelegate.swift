import AppKit
import AXKit
import LinerightCore

/// Menu-bar item, Accessibility permission, and starting the engine once trusted.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private lazy var engine = Engine(settings: settings)
    private var statusItem: NSStatusItem!
    private var icon: StatusIcon!
    private lazy var models = ModelsState()
    private lazy var installer = CheckerInstaller(store: engine.store)
    private lazy var setupWindow = SetupWindow(checker: installer, models: models)
    private lazy var modelsWindow = ModelsWindow(model: models)
    private lazy var updater = Updater(settings: settings, app: Bundle.main.bundleURL, current: version)
    private weak var updateItem: NSMenuItem?
    private var trustTimer: Timer?
    private var pingTimer: Timer?
    private var started = false
    private var offeredChecker = false
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.info("launch: pid \(ProcessInfo.processInfo.processIdentifier), bundle \(Bundle.main.bundleIdentifier ?? "none")")
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        icon = StatusIcon(item: statusItem)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        setupWindow.onAllowAccessibility = { [weak self] in self?.grantAccessibility() }
        setupWindow.onCheck = { [weak self] in self?.engine.pingChecker() }
        installer.onInstalled = { [weak self] in self?.engine.checker.ensure() }

        // Keep the checker's state current even before the engine starts (icon and menu read it).
        engine.onStatusChange = { [weak self] in self?.statusChanged() }
        engine.startChecker()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.engine.pingChecker()
                self?.checkForUpdate()
            }
        }
        prepareUpdater()
        checkForUpdate()
        updateIcon()

        // One global AX messaging timeout (a hung app costs ~1 s, then -25204).
        AXKit.setGlobalMessagingTimeout(1.0)

        // The permission is asked in context, from the setup window, not on launch.
        let trusted = AXIsProcessTrusted()
        Log.info("accessibility trusted: \(trusted)")
        if !trusted || !settings.didPromptAccessibility { setupWindow.show() }
        settings.didPromptAccessibility = true
        if trusted { startEngine() } else { pollTrust() }
    }

    func applicationWillTerminate(_ notification: Notification) { engine.checker.stop() }

    // MARK: updates

    private func checkForUpdate() {
        guard settings.checksForUpdates, UpdateCheck.override != nil || Date().timeIntervalSince(settings.lastUpdateCheck ?? .distantPast) > 86_400 else { return }
        settings.lastUpdateCheck = Date()
        Task {
            guard let latest = await UpdateCheck.latest() else { return }
            settings.latestVersion = latest.version
            Log.info("update check: latest \(latest.version), this is \(version)")
        }
    }

    private func prepareUpdater() {
        updater.log = { Log.info($0) }
        updater.quit = { NSApp.terminate(nil) }
        updater.onManualDownload = { NSWorkspace.shared.open(UpdateCheck.page) }
        updater.onFailure = { [weak self] in self?.showUpdateProblem($0) }
        updater.onChange = { [weak self] in self?.refreshUpdateItem() }
        updater.isBusy = { [weak self] in
            guard let self else { return false }
            return models.operation != nil || installer.operation != nil || Replacer.isPasting || engine.review.applying
        }
        // A moment later, so that an app that crashes while starting does not count as opened.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            do { try AppUpdate.finish(app: Bundle.main.bundleURL, current: version, settings: settings) } catch {
                Log.info("update: \(error)")
                showUpdateProblem(error)
            }
        }
    }

    @objc private func startUpdate() { updater.start() }

    /// The menu may be open while the update runs.
    private func refreshUpdateItem() {
        guard let updateItem, let latest = settings.latestVersion else { return }
        updateItem.title = updater.menuTitle(for: latest)
        updateItem.action = updater.phase == .idle ? #selector(startUpdate) : nil
        updateItem.isEnabled = updater.phase == .idle
    }

    /// Shown from the run loop: a window opened inside a main-queue task would hold up every other task,
    /// and with them the checking, until it closes.
    private func showUpdateProblem(_ error: Error) {
        RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.askAboutUpdate(error) } }
    }

    private func askAboutUpdate(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = L("Lineright wasn’t updated", "O Lineright não foi atualizado")
        alert.informativeText = downloadProblem(error)
        alert.addButton(withTitle: L("Try Again", "Tentar de novo"))
        alert.addButton(withTitle: L("Open Download Page", "Abrir página de download"))
        alert.addButton(withTitle: L("Cancel", "Cancelar"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: updater.start()
        case .alertSecondButtonReturn: NSWorkspace.shared.open(UpdateCheck.page)
        default: break
        }
    }

    @objc private func toggleUpdateCheck() {
        settings.checksForUpdates.toggle()
        settings.lastUpdateCheck = nil
        checkForUpdate()
    }

    // MARK: permission

    @discardableResult
    private func checkTrust(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Checks every 2 s until the user grants Accessibility, then starts.
    private func pollTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self, AXIsProcessTrusted() else { return }
            t.invalidate()
            MainActor.assumeIsolated {
                Log.info("accessibility trusted: true (granted while running)")
                self.startEngine()
                self.statusChanged()
            }
        }
    }

    private func startEngine() {
        guard !started else { return }
        started = true
        engine.start()
        updateIcon()
    }

    private func statusChanged() {
        updateIcon()
        setupWindow.update(trusted: AXIsProcessTrusted(), checker: engine.checkerReachable, state: engine.checker.state)
        if engine.checker.state == .missing, !offeredChecker {
            offeredChecker = true
            setupWindow.show()
        }
    }

    @objc private func showSetup() { setupWindow.show() }
    @objc private func showModels() { modelsWindow.show() }

    @objc private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Lineright",
            .credits: NSAttributedString(string: L("Spelling and grammar checked on this Mac with LanguageTool.",
                                                   "Ortografia e gramática verificadas neste Mac com o LanguageTool."),
                                         attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                      .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    @objc private func grantAccessibility() {
        checkTrust(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        pollTrust()
    }

    // MARK: menu

    private enum Status { case ok, offInApp(String), needsAccessibility, checkerMissing, checkerDown, starting }

    private var currentAppName: (id: String, name: String)? {
        guard let app = engine.frontmostApp ?? NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        return (id, app.localizedName ?? id)
    }

    private var status: Status {
        if !AXIsProcessTrusted() { return .needsAccessibility }
        if settings.isEnabled, let app = currentAppName, !settings.isAppEnabled(app.id) { return .offInApp(app.name) }
        guard settings.isEnabled else { return .ok }
        switch engine.checkerReachable {
        case false?: return engine.checker.state == .missing ? .checkerMissing : .checkerDown
        case nil: return .starting
        case true?: return .ok
        }
    }

    /// On, off (dimmed) or needing setup (badge).
    private func updateIcon() {
        let trusted = AXIsProcessTrusted()
        let on = settings.isEnabled && trusted
        let needsSetup = !trusted || (settings.isEnabled && engine.checkerReachable == false)
        icon.set(on: on, badge: needsSetup)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Build from the last known state, then refresh once the ping answers.
        buildMenu(menu)
        engine.client.ping { [weak self, weak menu] ok in
            guard let self, let menu else { return }
            self.engine.noteReachable(ok)
            self.updateIcon()
            self.buildMenu(menu)
        }
    }

    /// A status line only when something is wrong, then the toggles, the hotkey, setup,
    /// About and Quit. The same items always show; unavailable ones are disabled, not hidden.
    private func buildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        var line: String?
        switch status {
        case .ok: break
        case .offInApp(let name): line = L("Off in \(name)", "Desativado em \(name)")
        case .needsAccessibility: line = L("Needs Accessibility access", "Permita o acesso à Acessibilidade")
        case .checkerMissing: line = L("The checker isn’t installed yet", "O corretor ainda não foi instalado")
        case .checkerDown: line = L("The checker isn’t running", "O corretor não está em execução")
        case .starting: line = L("Starting the checker…", "Iniciando o corretor…")
        }
        if let line {
            menu.addItem(disabled(line))
            menu.addItem(.separator())
        }

        if let latest = settings.latestVersion, UpdateCheck.isNewer(latest, than: version) {
            let update = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            update.target = self
            menu.addItem(update)
            updateItem = update
            refreshUpdateItem()
            menu.addItem(.separator())
        }

        let toggle = NSMenuItem(title: L("Check Spelling and Grammar", "Verificar ortografia e gramática"), action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.state = settings.isEnabled ? .on : .off
        toggle.target = self
        menu.addItem(toggle)

        if let app = currentAppName {
            let enabled = settings.isAppEnabled(app.id)
            let item = NSMenuItem(title: enabled ? L("Turn Off in \(app.name)", "Desativar em \(app.name)")
                                                : L("Turn On in \(app.name)", "Ativar em \(app.name)"),
                                  action: #selector(toggleApp(_:)), keyEquivalent: "")
            item.representedObject = app.id
            item.target = self
            item.isEnabled = settings.isEnabled
            menu.addItem(item)

            let widget = NSMenuItem(title: L("Show Review Widget in \(app.name)", "Mostrar widget de revisão em \(app.name)"),
                                    action: #selector(toggleWidget(_:)), keyEquivalent: "")
            widget.representedObject = app.id
            widget.target = self
            widget.state = settings.widgetHidden(in: app.id) ? .off : .on
            menu.addItem(widget)
        }
        menu.addItem(offInItem())

        menu.addItem(.separator())
        // The hotkey hint: the key equivalent shows as "⌃⌥G" on the right. The real hotkey is the
        // Carbon one in Engine; this item only works while the menu is open.
        let show = NSMenuItem(title: L("Show Suggestion at Cursor", "Mostrar sugestão no cursor"), action: #selector(showAtCaret), keyEquivalent: "g")
        show.keyEquivalentModifierMask = [.control, .option]
        show.target = self
        show.isEnabled = started && settings.isEnabled
        menu.addItem(show)
        let review = NSMenuItem(title: L("Review Writing", "Revisar texto"), action: #selector(reviewWriting), keyEquivalent: "r")
        review.keyEquivalentModifierMask = [.control, .option]
        review.target = self
        review.isEnabled = started && settings.isEnabled
        menu.addItem(review)
        if settings.reviewEnabled {
            let automatic = NSMenuItem(title: L("Suggest Rewrites Automatically", "Sugerir reescritas automaticamente"), action: #selector(toggleAutomatic), keyEquivalent: "")
            automatic.target = self
            automatic.state = settings.automaticReview ? .on : .off
            menu.addItem(automatic)
        }
        if !settings.dictionary.isEmpty {
            let dictionary = NSMenuItem(title: L("Personal Dictionary", "Dicionário pessoal"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for word in settings.dictionary.sorted() {
                let item = NSMenuItem(title: L("Remove \(word)", "Remover \(word)"), action: #selector(forgetWord(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = word
                sub.addItem(item)
            }
            dictionary.submenu = sub
            menu.addItem(dictionary)
        }

        menu.addItem(.separator())
        let setup = NSMenuItem(title: L("Set Up Lineright…", "Configurar Lineright…"), action: #selector(showSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(setup)
        let models = NSMenuItem(title: L("AI Models…", "Modelos de IA…"), action: #selector(showModels), keyEquivalent: "")
        models.target = self
        menu.addItem(models)
        let updates = NSMenuItem(title: L("Check for Updates Daily", "Procurar atualizações diariamente"), action: #selector(toggleUpdateCheck), keyEquivalent: "")
        updates.target = self
        updates.state = settings.checksForUpdates ? .on : .off
        menu.addItem(updates)
        let about = NSMenuItem(title: L("About Lineright", "Sobre o Lineright"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Quit Lineright", "Encerrar Lineright"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// "Off in ›": the apps turned off from this menu; choosing one turns it back on.
    private func offInItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Off in", "Desativado em"), action: nil, keyEquivalent: "")
        let ids = settings.appsTurnedOff
        guard !ids.isEmpty else { item.isEnabled = false; return item }
        let sub = NSMenu()
        sub.addItem(.sectionHeader(title: L("Choose an app to turn it back on", "Escolha um app para reativar a revisão")))
        for (id, name) in ids.map({ ($0, appName($0)) }).sorted(by: { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }) {
            let i = NSMenuItem(title: name, action: #selector(turnOnApp(_:)), keyEquivalent: "")
            i.representedObject = id
            i.target = self
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                let img = NSWorkspace.shared.icon(forFile: url.path)
                img.size = NSSize(width: 16, height: 16)
                i.image = img
            }
            sub.addItem(i)
        }
        item.submenu = sub
        return item
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    @objc private func turnOnApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        settings.setApp(id, enabled: true)
        Log.info("app \(id): enabled (Off in menu)")
        if started { engine.settingsChanged() }
    }

    @objc private func showAtCaret() {
        Log.info("menu: Show Suggestion at Cursor")
        // Let the menu close and the target app get its key window back first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.engine.showAtCaret() }
    }

    @objc private func reviewWriting() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.engine.showReview() }
    }

    @objc private func toggleWidget(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        settings.toggleWidget(in: id)
        if started { engine.settingsChanged() }
    }

    @objc private func toggleAutomatic() {
        settings.automaticReview.toggle()
        if started { engine.configureReview() }
    }

    @objc private func forgetWord(_ sender: NSMenuItem) {
        guard let word = sender.representedObject as? String else { return }
        settings.dictionary.removeAll { $0 == word }
        if started { engine.settingsChanged() }
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    @objc private func toggleEnabled() {
        settings.isEnabled.toggle()
        Log.info("enabled: \(settings.isEnabled)")
        updateIcon()
        if started { engine.settingsChanged() }
    }

    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let now = !settings.isAppEnabled(id)
        settings.setApp(id, enabled: now)
        Log.info("app \(id): \(now ? "enabled" : "disabled")")
        if started { engine.settingsChanged() }
    }
}
