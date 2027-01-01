#!/usr/bin/env python3
"""Checks the tests, not the app: breaks one protection at a time and expects a test to fail.

Works on a copy of App/, never on the sources here. A mutation that survives means a rule nobody
tests. When code changes and a mutation no longer applies, update it here.

    scripts/mutation-check.py            # all
    scripts/mutation-check.py widget     # only those whose name contains "widget"
    scripts/mutation-check.py --part 1/4 # one share of them, for parallel CI jobs
"""
import concurrent.futures, os, pathlib, queue, re, shutil, subprocess, sys, tempfile

APP = pathlib.Path(__file__).resolve().parent.parent
CORE, UI = "Sources/LinerightCore/", "Sources/Lineright/"
# Builds, not tests, take the time. Rules of LinerightCore are checked without building the app.
WORKERS = max(1, min(3, (os.cpu_count() or 2) // 4)) # of each kind

# name: (the test that must fail, file, [(original, broken), ...], more files...)
MUTATIONS = {
    # Passwords
    "secure subrole is not blocked": ("testSecureAndSearchFieldsNeverChecked", CORE + "Exclusions.swift", [('[secureSubrole, "AXSearchField"]', '["AXSearchField"]')]),
    "password field is not remembered on focus": ("testFieldSeenAsPasswordStaysBlockedAfterItIsShown", UI + "Engine.swift", [
        ("if let field, FieldReader.isSecure(field) { secureFields[pid, default: []].insert(field) }", "")]),
    "remembered password field is opened anyway": ("testFieldSeenAsPasswordStaysBlockedAfterItIsShown", UI + "Engine.swift", [("guard !wasSecure else {", "guard true || wasSecure else {")]),
    "repeated focus keeps a password session": ("testRepeatedFocusOnAFieldThatBecameAPassword", UI + "Engine.swift", [("field == s.field, !wasSecure {", "field == s.field {")]),
    "switch to password is not remembered": ("testOpenSessionEndsWhenTheFieldBecomesAPassword", UI + "Engine.swift", [
        ("            self.secureFields[pid, default: []].insert(field)\n", "")]),
    "password memory outlives the app": ("testPasswordMemoryIsDroppedWhenTheAppQuits", UI + "Engine.swift", [("self?.secureFields[app.processIdentifier] = nil", "_ = (self, app)")]),
    "any app quitting clears the memory": ("testPasswordMemoryIsDroppedWhenTheAppQuits", UI + "Engine.swift", [
        ("self?.secureFields[app.processIdentifier] = nil", "_ = app; self?.secureFields = [:]")]),
    "timer does not notice a password": ("testOpenSessionEndsWhenTheFieldBecomesAPassword", UI + "FieldSession.swift", [
        ("    private func checkAnchor() {\n        guard !endIfSecure() else { return }\n", "    private func checkAnchor() {\n")]),
    "timer looks only when there are matches": ("testOpenSessionEndsWhenTheFieldBecomesAPassword", UI + "FieldSession.swift", [
        ("    private func checkAnchor() {\n        guard !endIfSecure() else { return }\n",
         "    private func checkAnchor() {\n        guard !matches.isEmpty, !endIfSecure() else { return }\n")]),
    # The session and the reader both refuse; either one is enough, so remove both.
    "password is read before a check": ("testFieldThatBecomesAPasswordBeforeTheCheckIsNotSent", UI + "FieldSession.swift", [
        ("    private func runCheck() {\n        guard !endIfSecure() else { return }\n", "    private func runCheck() {\n")],
        UI + "FieldReader.swift", [("FieldPolicy.blockedSubroles.contains(s) { return nil }", "s.isEmpty { return nil }")]),
    "ended session keeps the text": ("testSessionTextIsClearedWithMatches", UI + "FieldSession.swift", [("        snapshot = nil\n        checkedText = nil\n", "")]),
    "ended session keeps the matches": ("testSessionTextIsClearedWithMatches", UI + "FieldSession.swift", [
        ("        checkedText = nil\n        matches = []\n        hits = []\n        plan = nil\n", "        checkedText = nil\n")]),
    "log holds field text": ("testLogHoldsLengthsAndNeverText", UI + "FieldSession.swift", [('Log.info("check len=', 'Log.info("\\(text) check len=')]),
    # Names
    "AXIdentifier is not read": ("testEveryNameOfTheFieldIsRead", UI + "FieldReader.swift", [("[kAXIdentifierAttribute, ", "[")]),
    "AXDescription is not read": ("testEveryNameOfTheFieldIsRead", UI + "FieldReader.swift", [("kAXDescriptionAttribute, ", "")]),
    "AXPlaceholderValue is not read": ("testEveryNameOfTheFieldIsRead", UI + "FieldReader.swift", [("kAXPlaceholderValueAttribute,", "")]),
    "AXTitle is not read": ("testEveryNameOfTheFieldIsRead", UI + "FieldReader.swift", [('kAXTitleAttribute, "AXDOMIdentifier"', '"AXDOMIdentifier"')]),
    "AXTitleUIElement is not read": ("testEveryNameOfTheFieldIsRead", UI + "FieldReader.swift", [("names += [label.value, label.string(kAXTitleAttribute)]", "_ = label")]),
    "names are joined": ("testEachNameCountsOnItsOwn", CORE + "Exclusions.swift", [
        ("!names.contains(where: isBlockedName)", '!isBlockedName(names.joined(separator: " "))')]),
    "camelCase is not split": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [(r"(?<=\p{Ll})(?=\p{Lu})|", "")]),
    "acronyms are not split": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [(r"|(?<=\p{Lu})(?=\p{Lu}\p{Ll})", "")]),
    "accents are kept": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [(".folding(options: .diacriticInsensitive, locale: nil)", "")]),
    "underscores are kept": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [(r"[^\p{L}\p{N}]+", r"[^\p{L}\p{N}_]+")]),
    "numbered passwords pass": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [(r'|cpf|cnpj)\d*\b"#', r'|cpf|cnpj)\b"#')]),
    "Portuguese passwords pass": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [("|senhas?|", "|")]),
    "word boundaries are gone": ("testProseNamesAreChecked", CORE + "Exclusions.swift", [(r'#"\b(passwords?', '#"(passwords?')]),
    "short names match anywhere": ("testProseNamesAreChecked", CORE + "Exclusions.swift", [("|^((your|seu) )?(e ?mail", "|((your|seu) )?(e ?mail")]),
    "utility names pass": ("testSensitiveAndUtilityNamesAreBlocked", CORE + "Exclusions.swift", [("[sensitiveNamePattern, utilityNamePattern]", "[sensitiveNamePattern]")]),
    # Widget
    "widget shows for two words": ("testFewWordsHideTheWidgetOnlyInSingleLineFields", CORE + "WidgetPolicy.swift", [("minimumWordsInSingleLine = 3", "minimumWordsInSingleLine = 2")]),
    "widget needs four words": ("testThreeWordsShowTheWidget", CORE + "WidgetPolicy.swift", [("minimumWordsInSingleLine = 3", "minimumWordsInSingleLine = 4")]),
    "widget rule ignores the role": ("testFewWordsHideTheWidgetOnlyInSingleLineFields", CORE + "WidgetPolicy.swift", [('role == "AXTextField" ? minimumWordsInSingleLine : 1', "minimumWordsInSingleLine")]),
    "widget counts paths as words": ("testTextWithoutProseHidesTheWidgetInAnyField", CORE + "WidgetPolicy.swift", [("ProtectedText(text).prose", "text")]),
    "widget counts numbers as words": ("testTextWithoutProseHidesTheWidgetInAnyField", CORE + "WidgetPolicy.swift", [(r"word?.contains(where: \.isLetter) == true", "word != nil")]),
    "widget ignores the rule": ("testPathHidesTheWidget", UI + "ReviewPanel.swift", [("} else if tooLittleProse || settings", "} else if settings")]),
    "widget rule closes an open panel": ("testReviewShortcutOpensThePanelWithTheWidgetHidden", UI + "ReviewPanel.swift", [
        ("tooLittleProse = !expanded && text", "tooLittleProse = text"), ("        if expanded {\n            if !rewriting && valid", "        if expanded && !tooLittleProse {\n            if !rewriting && valid")]),
    "widget rule also hides underlines": ("testShortSubjectKeepsItsUnderlineWithoutTheWidget", UI + "FieldSession.swift", [
        ("self.matches = self.filter(report.matches, text)",
         "self.matches = WidgetPolicy.showsWidget(text: text, role: self.role) ? self.filter(report.matches, text) : []")]),
    "model reviews a path by itself": ("testAutomaticModelReviewWaitsForProse", UI + "ReviewPanel.swift", [("(settings.automaticReview && automaticReviewFits)", "settings.automaticReview")]),
    "model never reviews by itself": ("testAutomaticModelReviewWaitsForProse", UI + "ReviewPanel.swift", [("(settings.automaticReview && automaticReviewFits)", "false")]),
    # Updates
    "update ignores the SHA-256": ("testBadDownloadsChangeNothing", CORE + "AppUpdate.swift", [("        try file.asset.verify(image)\n", "")]),
    "update ignores the signature": ("testRefusesATamperedApp", CORE + "AppUpdate.swift", [("        try verifySignature(candidate)\n", "")]),
    "update ignores who signed": ("testRefusesAnotherCertificate", CORE + "AppUpdate.swift", [("SecStaticCodeCheckValidity(code, flags, rule)", "SecStaticCodeCheckValidity(code, flags, nil)")]),
    "update ignores the identifier": ("testRefusesAnotherIdentifier", CORE + "AppUpdate.swift", [("SecStaticCodeCheckValidity(code, flags, rule)", "SecStaticCodeCheckValidity(code, flags, nil)")]),
    "update follows links": ("testRefusesALinkToAnApp", CORE + "AppUpdate.swift", [("kind.isDirectory == true, kind.isSymbolicLink != true", "kind.isDirectory != nil"), ("        try verifySignature(candidate)\n", "        try verifySignature(candidate.resolvingSymlinksInPath())\n")]),
    "update accepts an unexpected version": ("testRefusesSameOlderOrUnexpectedVersion", CORE + "AppUpdate.swift", [('info?["CFBundleShortVersionString"] as? String == version', 'info?["CFBundleShortVersionString"] is String')]),
    "update accepts an older version": ("testRefusesSameOlderOrUnexpectedVersion", CORE + "AppUpdate.swift", [("              UpdateCheck.isNewer(version, than: current) else", "              !version.isEmpty else")]),
    "update downloads from anywhere": ("testDownloadsOnlyFromOurReleases", CORE + "UpdateCheck.swift", [("url.absoluteString.hasPrefix(files.absoluteString)", "!url.absoluteString.isEmpty")]),
    "update goes on without a SHA-256": ("testReleaseWithoutDigestOrImageHasNoFile", CORE + "UpdateCheck.swift", [
        ('digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil', "!digest.isEmpty")]),
    "update without a certificate": ("testOnlyACertificateGivesARequirement", CORE + "AppUpdate.swift", [
        ("let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty,", "info != nil,")]),
    "app in place is not checked again": ("testSwapChecksTheAppInItsPlace", CORE + "AppUpdate.swift", [("do { try verify(app, is: prepared.version) } catch {", "do { try Task.checkCancellation() } catch {")]),
    "old app does not return": ("testOldVersionReturnsWhenTheNewOneDoesNotOpen", CORE + "AppUpdate.swift", [(' && mv "$3" "$2"', "")]),
    "an earlier sign counts": ("testOldVersionReturnsWhenTheNewOneDoesNotOpen", CORE + "AppUpdate.swift", [("        if fm.fileExists(atPath: sign.path) { try fm.removeItem(at: sign) }\n", "")]),
    "new app opens before the old one quits": ("testReopensTheNewVersionAfterTheOldOneQuits", CORE + "AppUpdate.swift", [('while kill -0 "$1" 2>/dev/null; do', "while false; do")]),
    "old version signs for the new one": ("testFinishSignsOnlyForTheVersionThatWasInstalled", CORE + "AppUpdate.swift", [("guard pending == current else", "guard !pending.isEmpty else")]),
    "update interrupts other work": ("testOneClickDownloadsChecksWaitsAndSwaps", CORE + "Updater.swift", [("while isBusy() {", "while isBusy(), phase == .idle {")]),
    "second click starts again": ("testOneClickDownloadsChecksWaitsAndSwaps", CORE + "Updater.swift", [("        guard phase == .idle else { return }\n", "")]),
}


def build(folder):
    result = subprocess.run(["swift", "build", "--build-tests"], cwd=folder, capture_output=True, text=True)
    return None if result.returncode == 0 else (result.stdout + result.stderr)[-3000:]


def failures(folder, tests):
    """Which of `tests` fail. Raises when one of them did not run at all."""
    pattern = "(EngineE2ETests|ExclusionTests|WidgetPolicyTests|UpdateTests)/(" + "|".join(sorted(tests)) + ")$"
    result = subprocess.run(["swift", "test", "--skip-build", "--filter", pattern], cwd=folder,
                            capture_output=True, text=True, timeout=300)
    outcome = dict(re.findall(r"Test Case '-\[\w+\.\w+ (\w+)\]' (passed|failed)", result.stdout + result.stderr))
    if missing := set(tests) - set(outcome):
        raise RuntimeError(f"did not finish: {', '.join(sorted(missing))}\n{(result.stdout + result.stderr)[-1500:]}")
    return {test for test, state in outcome.items() if state == "failed"}


def is_pure(name):
    return all(file.startswith(CORE) for file in MUTATIONS[name][1::2])


def check(name, folder):
    """None when the expected test catches the mutation, else what went wrong."""
    test, *parts = MUTATIONS[name]
    originals = {}
    try:
        for file, edits in zip(parts[::2], parts[1::2]):
            path = folder / file
            text = originals.setdefault(path, path.read_text())
            for old, new in edits:
                if text.count(old) != 1:
                    return f"OUTDATED, found {text.count(old)} times in {file}: {old.strip()[:70]!r}"
                text = text.replace(old, new)
            path.write_text(text)
        if errors := build(folder):
            return f"DOES NOT COMPILE\n{errors}"
        return None if failures(folder, {test}) else f"SURVIVED {test}"
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        return f"BROKEN RUN, {error}"
    finally:
        for path, text in originals.items():
            path.write_text(text)


def main():
    chosen, wanted = list(MUTATIONS), sys.argv[1:]
    if wanted[:1] == ["--part"]:
        part, parts = map(int, wanted[1].split("/"))
        chosen = chosen[part - 1::parts]
    elif wanted:
        chosen = [name for name in chosen if wanted[0].lower() in name.lower()]
    if not chosen:
        sys.exit(f"No mutation matches {wanted}")
    problems = 0
    with tempfile.TemporaryDirectory(prefix="lineright-mutation-") as tmp:
        free = {True: queue.Queue(), False: queue.Queue()}

        def prepare(number, pure):
            # The control: the same tests pass on the untouched copy, under the same load.
            folder = pathlib.Path(tmp).resolve() / f"{pure}{number}" / "App"
            shutil.copytree(APP, folder, ignore=shutil.ignore_patterns(".build", "build", "LocalModel", ".swiftpm"))
            if pure:
                package = folder / "Package.swift"
                lines = package.read_text().splitlines()
                package.write_text("\n".join(l for l in lines if ".executable" not in l and "LinerightE2ETests" not in l))
            if errors := build(folder):
                return errors
            if failed := failures(folder, {MUTATIONS[name][0] for name in chosen if is_pure(name) == pure}):
                return f"these fail before any mutation: {', '.join(sorted(failed))}"
            free[pure].put(folder)

        def work(name):
            folder = free[is_pure(name)].get()
            try:
                return name, check(name, folder)
            finally:
                free[is_pure(name)].put(folder)

        kinds = {is_pure(name) for name in chosen}
        copies = [(number, pure) for pure in kinds for number in range(WORKERS)]
        with concurrent.futures.ThreadPoolExecutor(WORKERS) as slow, concurrent.futures.ThreadPoolExecutor(WORKERS) as fast:
            pools = {False: slow, True: fast}
            ready = [pools[pure].submit(prepare, number, pure) for number, pure in copies]
            if errors := [job.result() for job in ready if job.result()]:
                sys.exit(errors[0])
            for job in [pools[is_pure(name)].submit(work, name) for name in chosen]:
                name, problem = job.result()
                problems += problem is not None
                print(f"{name}: {problem}" if problem else f"caught    {name}  ({MUTATIONS[name][0]})", flush=True)
    print(f"\n{len(chosen) - problems} of {len(chosen)} caught")
    sys.exit(1 if problems else 0)


main()
