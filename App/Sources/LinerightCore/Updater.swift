import Foundation

/// One click from the menu: download, check, wait for other work, swap and reopen.
@MainActor
public final class Updater {
    public enum Phase: Equatable, Sendable { case idle, downloading(percent: Int), verifying, waiting, reopening }

    public private(set) var phase = Phase.idle { didSet { if phase != oldValue { onChange?() } } }
    public var onChange: (() -> Void)?
    public var onFailure: ((Error) -> Void)?
    /// GitHub's answer can't be checked, so the person has to download it.
    public var onManualDownload: (() -> Void)?
    /// True while quitting would lose something: another download or a fix being pasted.
    public var isBusy: () -> Bool = { false }
    public var quit: () -> Void = {}
    public var log: (String) -> Void = { _ in }

    private let settings: Settings
    private let update: AppUpdate?
    private let latest: @Sendable () async -> Release?
    private let reopen: (AppUpdate, AppUpdate.Prepared) throws -> Void
    private let pause: Duration

    public convenience init(settings: Settings, app: URL, current: String) {
        self.init(settings: settings, update: AppUpdate(app: app, current: current), latest: { await UpdateCheck.latest() })
    }

    init(settings: Settings, update: AppUpdate?, latest: @escaping @Sendable () async -> Release?,
         pause: Duration = .milliseconds(500), reopen: @escaping (AppUpdate, AppUpdate.Prepared) throws -> Void = { try $0.reopen($1) }) {
        self.settings = settings
        self.update = update
        self.latest = latest
        self.pause = pause
        self.reopen = reopen
    }

    /// The menu item for a newer version. While an update runs it only tells how far it got.
    public func menuTitle(for version: String) -> String {
        switch phase {
        case .idle where update == nil: return L("Download Lineright \(version)…", "Baixar Lineright \(version)…")
        case .idle: return L("Update to \(version)…", "Atualizar para \(version)…")
        case .downloading(let percent): return L("Downloading the update: \(percent)%", "Baixando a atualização: \(percent)%")
        case .verifying: return L("Checking the update…", "Conferindo a atualização…")
        case .waiting: return L("The update waits for another download…", "A atualização aguarda outro download…")
        case .reopening: return L("Reopening Lineright…", "Reabrindo o Lineright…")
        }
    }

    public func start() {
        guard phase == .idle else { return }
        guard let update else { onManualDownload?(); return }
        phase = .downloading(percent: 0)
        Task { await run(update) }
    }

    private func run(_ update: AppUpdate) async {
        var prepared: AppUpdate.Prepared?
        do {
            guard let release = await latest() else { throw UpdateError.noAnswer }
            settings.latestVersion = release.version
            guard UpdateCheck.isNewer(release.version, than: update.current) else { throw UpdateError.wrongVersion }
            guard let file = release.file else {
                log("update: \(release.version) can't be checked, opening the page")
                phase = .idle
                onManualDownload?()
                return
            }
            log("update: downloading \(release.version)")
            let new = try await update.prepare(release) { [weak self] event in
                Task { @MainActor in self?.note(event, of: file.asset.bytes) }
            }
            prepared = new
            while isBusy() {
                phase = .waiting
                try await Task.sleep(for: pause)
            }
            phase = .reopening
            settings.pendingUpdate = new.version
            try update.swap(new)
            log("update: \(update.current) replaced with \(new.version), reopening")
            do { try reopen(update, new) } catch {
                try update.undo(new)
                throw error
            }
            quit()
        } catch {
            settings.pendingUpdate = nil
            prepared?.discard()
            log("update: failed: \(error)")
            phase = .idle
            onFailure?(error)
        }
    }

    /// Progress arrives in tasks of its own, so a late one must not undo a later phase.
    private func note(_ event: ModelStore.Event, of total: Int64) {
        guard case .downloading(let percent) = phase else { return }
        switch event {
        case .transferring(let bytes): phase = .downloading(percent: max(percent, min(100, Int(bytes * 100 / max(total, 1)))))
        case .verifying: phase = .verifying
        }
    }
}
