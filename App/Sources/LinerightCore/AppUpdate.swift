import Foundation
import Security

public enum UpdateError: LocalizedError {
    case untrusted, wrongVersion, swapFailed, noAnswer, didNotOpen(String)

    public var errorDescription: String? {
        switch self {
        case .untrusted: return L("The new version isn’t signed by Lineright, so it wasn’t installed.",
                                  "A versão nova não tem a assinatura do Lineright e não foi instalada.")
        case .wrongVersion: return L("The file holds another version, so it wasn’t installed.",
                                     "O arquivo contém outra versão e não foi instalado.")
        case .swapFailed: return L("Lineright couldn’t replace the app. Your current version is still here.",
                                   "O Lineright não conseguiu trocar o app. Sua versão atual continua aqui.")
        case .noAnswer: return L("GitHub didn’t answer. Check your internet and try again.",
                                 "O GitHub não respondeu. Verifique sua internet e tente novamente.")
        case .didNotOpen(let version): return L("Lineright \(version) didn’t open, so the previous version is back.",
                                                "O Lineright \(version) não abriu, então a versão anterior voltou.")
        }
    }
}

/// Replaces this app with a newer one signed with the same certificate. The download is never opened
/// or moved into place before the copy we install has been checked.
public struct AppUpdate: Sendable {
    /// The installed app, and the version it has now.
    let app: URL
    let current: String
    /// What the new app's signature must satisfy: our identifier and our certificate.
    let requirement: String

    /// Nil when this copy can't update itself: it has no certificate to compare with, or can't be replaced
    /// (still in the disk image, moved aside by macOS, or in a folder we can't change).
    public init?(app: URL, current: String) {
        guard let requirement = Self.requirement(of: app), Self.replaceable(app) else { return nil }
        self.init(app: app, current: current, requirement: requirement)
    }

    init(app: URL, current: String, requirement: String) {
        self.app = app
        self.current = current
        self.requirement = requirement
    }

    var backup: URL { app.deletingLastPathComponent().appendingPathComponent("Lineright-previous.app") }

    static func replaceable(_ app: URL) -> Bool {
        let fm = FileManager.default
        return !app.path.contains("/AppTranslocation/") && fm.isWritableFile(atPath: app.path)
            && fm.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    /// The app's own designated requirement. Ad-hoc signatures have no certificate, so nothing to hold on to.
    static func requirement(of app: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?, requirement: SecRequirement?, text: CFString?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }

    /// The signature is intact, nested code included, and comes from our certificate.
    func verifySignature(_ candidate: URL) throws {
        var code: SecStaticCode?, rule: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else { throw UpdateError.untrusted }
    }

    func verify(_ candidate: URL, is version: String) throws {
        let kind = try candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard kind.isDirectory == true, kind.isSymbolicLink != true else { throw UpdateError.untrusted }
        try verifySignature(candidate)
        let plist = try Data(contentsOf: candidate.appending(path: "Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        guard info?["CFBundleShortVersionString"] as? String == version,
              UpdateCheck.isNewer(version, than: current) else { throw UpdateError.wrongVersion }
    }

    /// A checked copy of the new app, on the same disk as the installed one.
    struct Prepared: Sendable {
        let app: URL
        let folder: URL
        let version: String
        func discard() { try? FileManager.default.removeItem(at: folder) }
    }

    func prepare(_ release: Release, progress: @escaping @Sendable (ModelStore.Event) -> Void) async throws -> Prepared {
        guard let file = release.file else { throw CocoaError(.fileReadCorruptFile) }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Lineright-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }

        let image = work.appendingPathComponent("Lineright.dmg")
        try await FileTransfer(target: image) { progress(.transferring($0)) }.download(file.url)
        progress(.verifying)
        try file.asset.verify(image)

        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        let prepared = Prepared(app: folder.appendingPathComponent("Lineright.app"), folder: folder, version: release.version)
        do {
            try await copyApp(from: image, mount: work.appendingPathComponent("image"), to: prepared.app)
            try verify(prepared.app, is: release.version)
            return prepared
        } catch {
            prepared.discard()
            throw error
        }
    }

    private func copyApp(from image: URL, mount: URL, to copy: URL) async throws {
        try await runTool("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path)
        let result: Result<Void, Error>
        do {
            try await runTool("/usr/bin/ditto", mount.appendingPathComponent("Lineright.app").path, copy.path)
            result = .success(())
        } catch { result = .failure(error) }
        do { try await runTool("/usr/bin/hdiutil", "detach", mount.path) }
        catch { try? await runTool("/usr/bin/hdiutil", "detach", "-force", mount.path) }
        try result.get()
    }

    /// Puts the new app in place and keeps the old one beside it, until the new one has opened.
    func swap(_ prepared: Prepared) throws {
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: backup.path) { try fm.trashItem(at: backup, resultingItemURL: nil) }
            _ = try fm.replaceItemAt(app, withItemAt: prepared.app, backupItemName: backup.lastPathComponent,
                                     options: .withoutDeletingBackupItem)
        } catch {
            if !fm.fileExists(atPath: app.path) { try? fm.moveItem(at: backup, to: app) }
            throw UpdateError.swapFailed
        }
        do { try verify(app, is: prepared.version) } catch {
            try undo(prepared)
            throw error
        }
    }

    /// The old app goes back to its place.
    func undo(_ prepared: Prepared) throws {
        try FileManager.default.moveItem(at: app, to: prepared.folder.appendingPathComponent("refused.app"))
        try FileManager.default.moveItem(at: backup, to: app)
    }

    // MARK: reopening

    /// Waits for this app to quit, opens the new one and waits for its sign. Without it, the old one comes back.
    /// Arguments: pid, app, old app, sign file, seconds to wait, scratch folder, the tool that opens apps.
    private static let reopenScript = """
    n=0
    while kill -0 "$1" 2>/dev/null; do
        n=$((n + 1))
        [ $n -eq 100 ] && kill "$1"
        [ $n -eq 150 ] && kill -9 "$1"
        sleep 0.1
    done
    "$7" "$2"
    n=0
    while [ $n -lt $(($5 * 5)) ]; do
        if [ -e "$4" ]; then rm -rf "$6"; exit 0; fi
        n=$((n + 1))
        sleep 0.2
    done
    [ -d "$3" ] || exit 1
    ps -axo pid=,comm= | while read -r pid path; do
        case "$path" in "$2"/Contents/MacOS/*) kill -9 "$pid" ;; esac
    done
    mkdir -p "$6"
    mv "$2" "$6/failed.app" && mv "$3" "$2"
    rm -rf "$6"
    "$7" "$2"
    """

    /// The caller quits the app right after this.
    func reopen(_ prepared: Prepared, sign: URL = Self.sign, pid: Int32 = ProcessInfo.processInfo.processIdentifier,
                wait: Int = 30, opener: String = "/usr/bin/open") throws {
        let fm = FileManager.default
        try fm.createDirectory(at: sign.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: sign.path) { try fm.removeItem(at: sign) }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", Self.reopenScript, "lineright-update", "\(pid)", app.path, backup.path, sign.path,
                           "\(wait)", prepared.folder.path, opener]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
    }

    public static let sign = URL.applicationSupportDirectory.appending(path: "Lineright/Update/opened")

    /// Called once the app is up. Tells the script that it opened and moves the old version to the Trash.
    /// Throws when this is the old version, back because the new one did not open.
    public static func finish(app: URL, current: String, settings: Settings, sign: URL = Self.sign) throws {
        guard let pending = settings.pendingUpdate else { return }
        settings.pendingUpdate = nil
        guard pending == current else { throw UpdateError.didNotOpen(pending) }
        let fm = FileManager.default
        try? fm.createDirectory(at: sign.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(current.utf8).write(to: sign)
        let backup = AppUpdate(app: app, current: current, requirement: "").backup
        if fm.fileExists(atPath: backup.path) { try? fm.trashItem(at: backup, resultingItemURL: nil) }
    }
}
