# Lineright

Menu-bar app that underlines spelling and grammar mistakes in the focused text field of any app and lets you click an underline to fix it. Checks run on LanguageTool, on this Mac.

## Build

On Apple silicon the bundle build also needs Xcode with the Metal toolchain
(`xcrun metal --version`; if missing, `xcodebuild -downloadComponent MetalToolchain`).
The first build fetches the pinned Swift dependencies in `LocalModel/` and
compiles MLX's shaders. A bare `swift build` does not package the inference helper.

```bash
cd App
swift test                 # unit and end-to-end tests (needs a screen, not the permission)
scripts/mutation-check.py  # breaks each protection in a copy and expects a test to fail
scripts/build-app.sh       # release build -> App/build/Lineright.app
LINERIGHT_FRESH_BUILD=1 scripts/build-app.sh  # separate signed build/release.*/Lineright.app
```

`build-app.sh` signs with the first "Apple Development" identity in the keychain. Without one, it uses the self-signed "Lineright Local Signing" certificate (create it once with `scripts/make-signing-cert.sh`); the Accessibility grant is tied to that certificate, so it **survives rebuilds**. With neither, it signs ad-hoc and prints a warning: then macOS ties the grant to that exact build, so after every rebuild you must turn Lineright on again (see below). To reset a stale grant: `tccutil reset Accessibility io.github.vitorferraz.lineright`, relaunch, and switch it on.

## Tests

- `LinerightCoreTests`: pure logic.
- `LinerightE2ETests/EngineE2ETests.swift`: the real engine on real AppKit fields, read through Accessibility, with a stand-in checker that records every text it receives. A process can read its own fields without the permission.
- `LinerightE2ETests/BrowserE2ETests.swift`: the same engine on `Tools/testpage` in Chrome (with a temporary profile) and Safari. Skipped unless the terminal has the Accessibility permission. `LINERIGHT_BROWSER_TESTS=1` also opens the page in Safari and turns every skip into a failure.
- `scripts/mutation-check.py`: a mutation that survives is a rule without a test.

GitHub Actions (`.github/workflows/tests.yml`) runs all of them on every push to `main` and every pull request, plus the published checker package and the app bundle.

## Reviewing suggestions

Click an underline or press Control-Option-G for a quick fix. Open the floating counter or press Control-Option-R to review all suggestions in reading order, filter by type, expand a reason, accept, ignore, or save a spelling. The counter excludes rewrites; checking, partial results and unavailable service have distinct states. The counter stays hidden when there is no prose (only paths, URLs, addresses or numbers) and in single-line fields with fewer than three words; underlines and Control-Option-R still work there. Hide the widget per app from the menu without disabling rules. Tab, Shift-Tab, arrows, Return and Escape work when opened by keyboard.

Auto uses sentence-level evidence and recent context within the focused field. English and Brazilian Portuguese can coexist: “O deploy foi adiado” should keep `deploy`; “Please send the relatrio tomorrow” can suggest `relatório`. Unknown words are not always identifiable. Choose PT-BR or EN-US to check that field in only one language; select Auto to resume detection. UI labels follow the system language, not the document. Rule explanations come from LanguageTool.

## Optional local writing assistant

Menu bar → **AI Models…** → **Download** (2.6 GB), or **Import Folder…**
and choose a folder that already has the pinned files.
The importer copies only the eight pinned files. Installation checks size and
SHA-256 before publishing under `~/Library/Application Support/Lineright/Models/`.
Cancel discards the partial transfer; retry starts again. Removing the model
moves only the app's copy to Trash, not the original import folder.

A finished download turns the model on. **Activate** verifies the snapshot again and runs an offline sample in the
bundled Swift MLX helper. It saves the selected revision only after a successful
correction. No Python installation or external inference server is needed.

- **Rewrite** opens a comparison. Control-Option-R with a selection and an active model opens it directly.
  Choose Fix grammar, Natural, Professional, Concise or Friendly. Tab and
  Shift-Tab move through actions in keyboard mode; Return accepts the focused
  action and Escape closes the preview. No suggestion is automatically applied.
- Selected text takes priority. Without a selection, messages up to 1,000
  UTF-16 units are reviewed in full, otherwise the current paragraph is used.
  Select a smaller passage for longer paragraphs. Fields over 20,000 units,
  partial selections inside protected literals and literal-only text are skipped.
- **Review Automatically** schedules proofreading after 1.5 seconds of inactivity.
  Disable it for manual reviews only. Style rewrites are always on demand. The
  local worker uses a new conversation per request and releases the model after
  ten idle minutes or on memory pressure when idle.
- A trailing file path or URL is displayed separately with a lock and kept out
  of the edit. Inline literals are masked before generation and checked after
  restoration. LanguageTool suggestions overlapping protected text are hidden.
  For ambiguous paths containing spaces, protection can extend to the end of
  the line. Review the preview: literal checks cannot guarantee meaning.
- **Replace text** verifies the focused field, selection and source again.
  **Copy** includes the unchanged suffix. Complex rich content may offer only
  Copy. Web replacement uses the clipboard temporarily and does not send Return.
- For a single misspelled word choose **Add to Dictionary** in the review panel or
  popup. Use **Personal Dictionary** in the menu to forget a saved word.

Optional integration tests (from `App/`): `GEMMA_IMPORT="$PWD/../build/gemma4" GEMMA_DOWNLOAD_TEST=1 swift test`.
These check the full local snapshot and exercise live download progress and
cancellation against small tokenizer files, not the multi-gigabyte weights.
Add `GEMMA_HELPER="$PWD/build/Lineright.app/Contents/MacOS/WritingModel"`
after building the app to exercise native bilingual inference.

## Run

1. Nothing to start: the setup window downloads the checker and the app runs it. If a LanguageTool already answers on port 8081 (`brew services start languagetool`), the app uses that one instead.
2. `open App/build/Lineright.app`. No Dock icon; look for three lines and a check in the menu bar.
3. Grant Accessibility: **System Settings → Privacy & Security → Accessibility → turn on Lineright**. The first launch shows the system prompt. Later, use "Grant Accessibility…" in the menu. The app checks every 2 s and starts by itself once it is allowed. No restart is needed.
4. If the toggle is on but the menu still says "Grant Accessibility…" (common after an ad-hoc rebuild), select Lineright in that list, remove it with "−", and add `App/build/Lineright.app` again with "+".

Menu: a status line only when something is wrong, "Update to <version>…" when there is one, the on/off switch, "Turn Off in <app>" / "Turn On in <app>" for the frontmost app, "Off in ›" to turn other apps back on, "Show Suggestion at Cursor" (⌃⌥G), "Set Up Lineright…" (Accessibility, checker and AI model), About, Quit. The menu-bar icon is dimmed when off and gets an orange badge when setup is needed. Settings are stored in UserDefaults (`io.github.vitorferraz.lineright`).

Log: `~/Library/Logs/Lineright.log`, also in the unified log (`log stream --predicate 'subsystem == "io.github.vitorferraz.lineright"'`). It records focus changes, check results (lengths and rule ids, never the text) and fix outcomes.

## How it works

1. **Focus**: frontmost app from `NSWorkspace`, then the app's `AXFocusedUIElement` (the system-wide query can fail). Driven by `AXFocusedUIElementChanged`, with a 250 ms poll as a safety net. Electron apps get `AXManualAccessibility = true` and Chromium browsers get `AXEnhancedUserInterface = true` on every activation. The poll picks the field up once the tree exists (~2 s).
2. **Eligibility**: secure and search fields are never read. `AXTextArea` is checked. `AXTextField` is checked too (`FieldPolicy.checkSingleLineFields`, flip it to skip inputs). A field seen as a secure field is remembered until its app quits and stays off after "show password"; a field that becomes secure ends its session within 0.25 s. Fields whose identifier, description, placeholder, title, label or DOM id matches a keyword list in English or Portuguese (password, senha, CPF, search, login, path…) are skipped. The list is a best effort: a password shown in a field with no telling name, never seen as secure, can still be read. Terminals, IDEs and password managers are disabled by default, and the menu overrides that per app.
3. **Reading**: `AXValue`. Chromium contenteditable fields (e.g. the Claude composer) are read through their `AXStaticText` leaves to map offsets, because block breaks shift selection offsets by one per paragraph. A ProseMirror placeholder (`is-editor-empty`) counts as an empty field.
4. **Checking**: 0.6 s after the last change, `LanguagePlan` groups adjacent sentences in original UTF-16 coordinates. `BilingualChecker` sends explicit locales to localhost, reuses unchanged blocks in the same field, and considers the other language for eligible spelling alerts. Editing cancels pending requests. Results must match the current ticket and exact field bytes.
5. **Underlines**: `AXBoundsForRange`, split per visual line and clipped to the field. A click-through panel draws garnet solid spelling, amber dashed grammar and amethyst dotted style indicators. Underlines hide during typing, scrolling and window movement.
6. **Fixing**: the non-activating popup offers up to five replacements. Keyboard mode temporarily takes focus. Native fields use `AXSelectedTextRange` and `AXSelectedText`, verified by re-reading. Chromium/Electron use synthetic keys or temporary paste with clipboard restoration. Undo behavior varies by editor.

## Files

| File | Responsibility |
|---|---|
| `Package.swift` | Targets: `AXKit`, `LinerightCore` (pure logic, tested), `Lineright` (app), `LinerightCoreTests`, `LinerightE2ETests` |
| `Sources/AXKit/AXElement.swift` | Typed AXUIElement wrapper, errors, AX ↔ AppKit rect conversion |
| `Sources/AXKit/LineSplitter.swift` | Per-line split of a range (height binary search, cached) |
| `Sources/AXKit/Observer.swift` | AXObserver wrapper with integer refcons |
| `Sources/AXKit/TextSource.swift` | Editable root, Electron detection, AXManualAccessibility / AXEnhancedUserInterface |
| `Sources/AXKit/SyntheticKeys.swift` | Synthetic unicode typing with tagged events |
| `Sources/LinerightCore/EngineStore.swift`, `Download.swift` | The checker package: pinned size and SHA-256, download, unpacking |
| `Sources/LinerightCore/LanguageToolService.swift` | Finds or runs the checker on a free local port, restarts it, ends it with the app |
| `Sources/LinerightCore/UpdateCheck.swift` | Daily question to GitHub about the latest version, and the size and SHA-256 of its disk image |
| `Sources/LinerightCore/AppUpdate.swift` | Checks a new version's certificate, swaps the apps, reopens, and brings the old one back |
| `Sources/LinerightCore/Updater.swift` | The steps of an update and the menu text for each |
| `Sources/LinerightCore/LanguageTool.swift` | `Match`, response parsing, form body, HTTP client and ping |
| `Sources/LinerightCore/LanguageChooser.swift` | en-US / pt-BR choice |
| `Sources/LinerightCore/OffsetMap.swift` | Value space ↔ selection/leaf space for contenteditable |
| `Sources/LinerightCore/CheckTracker.swift` | Stale-response tickets, notification dedupe, session ignore list |
| `Sources/LinerightCore/Exclusions.swift` | Default-disabled apps, field eligibility rules |
| `Sources/LinerightCore/WidgetPolicy.swift` | When the floating counter is worth showing |
| `Sources/LinerightCore/Settings.swift` | UserDefaults (on/off, per-app overrides) |
| `Sources/LinerightCore/Palette.swift` | Colour tokens of `../DESIGN.md`, contrast-tested |
| `Sources/LinerightCore/SentenceContext.swift` | The words around an issue, for the card |
| `Sources/LinerightCore/TextUtils.swift` | Range trimming, changed-span diff, paste-needed check |
| `Sources/Lineright/main.swift`, `AppDelegate.swift` | Startup, permission prompt and 2 s trust poll, status menu |
| `Sources/Lineright/Engine.swift` | Wires focus, field session, event taps and popup |
| `Sources/Lineright/FocusTracker.swift` | Frontmost app, AX setup per app, focused element |
| `Sources/Lineright/FieldReader.swift` | Field class (native / form control / contenteditable), text, leaves, placeholder |
| `Sources/Lineright/FieldSession.swift` | Per-field observers, debounce, checks, rects, hit-testing, apply |
| `Sources/Lineright/FieldGeometry.swift` | Visible frame and per-line underline rects |
| `Sources/Lineright/UnderlinePanel.swift` | Overlay panel and patterned underline drawing |
| `Sources/Lineright/ReviewPanel.swift`, `ReviewList.swift` | Counter, list, keyboard actions and optional local rewrite comparison |
| `Sources/Lineright/EventTaps.swift` | Listen-only tap (mouse down, scroll), Escape monitor |
| `Sources/Lineright/SuggestionPopup.swift` | Suggestion card (SwiftUI) in a non-activating panel |
| `Sources/Lineright/Components.swift` | Buttons, labels and marked text shared by the card and the panel |
| `Sources/Lineright/Theme.swift` | Adaptive colours, spacing, radii, underline shape |
| `Sources/Lineright/Icon.swift`, `IconShapes.swift` | Animated icon view; shapes generated by `scripts/make-icons.py` |
| `Sources/Lineright/Replacer.swift` | Applying a fix: AXSelectedText, typing, paste fallback, verification |
| `Sources/Lineright/Log.swift` | Unified log + `~/Library/Logs/Lineright.log` |
| `scripts/build-app.sh` | Release build, `.app` bundle, signing |
| `scripts/build-engine.sh` | Builds the checker package from pinned LanguageTool and Temurin files |
| `scripts/make-dmg.sh`, `dmg-layout.py` | Disk image, with optional notarization |

## Release

1. Set the version in `VERSION` and run `scripts/build-app.sh`, always with the same certificate: macOS ties the Accessibility grant to it. Releases use "Lineright Local Signing" since 1.0.1.
2. Run `scripts/make-dmg.sh` and publish the image as `Lineright.dmg` in a release tagged `v<version>`. The README links to that name.
3. When the checker changes, raise `ENGINE_VERSION` in `build-engine.sh`, publish its file in a **pre-release** tagged `engine-<version>`, and pin the new size and SHA-256 in `EngineStore.swift`. A pre-release never becomes the "latest" that the update check reads. `LINERIGHT_ENGINE_URL` points the app at a local copy for testing, and `LINERIGHT_ENGINE_TEST=1 swift test --filter testRealPackage` installs and runs the published one.

### Updating from inside the app

"Update to" downloads `Lineright.dmg` from the latest release, compares its size and SHA-256 with GitHub's answer, and checks the copy it will install: intact signature, the designated requirement of the running app (identifier and certificate) and a newer version. The old app stays beside the new one as `Lineright-previous.app` until the new one has opened, then goes to the Trash. Without a sign within 30 seconds, a small script puts the old one back.

- **Never release with another certificate.** Installed copies refuse it, and everyone has to update by hand. Keep a backup of the "Lineright Local Signing" key.
- Builds signed ad-hoc, or in a folder that can't be changed, only open the download page.
- To test an update before publishing it, serve `latest.json` (GitHub's answer, with `browser_download_url` beside it) and run `open --env LINERIGHT_UPDATE_URL=http://127.0.0.1:8000/latest.json -a Lineright`. Every check still applies.

## Evaluation and limits

Run `LT_BENCH=baseline swift test --filter BilingualTests.testLocalCorpus` and repeat with `LT_BENCH=current` against the same running LanguageTool. The synthetic fixture alternates calibration and evaluation rows within each group. Counts are extra alerts, corrections containing the reference at the expected word, and annotated errors. Timing excludes the 600 ms debounce and editor rendering. For native model evaluation add `WRITING_BENCH="$PWD/../Tools/writing-bench"` to the `GEMMA_IMPORT` and `GEMMA_HELPER` environment and run `swift test --filter testSyntheticWritingBench`. Use only synthetic data: this opt-in benchmark prints example outputs.

AX reads and geometry are still on the main thread. LanguageTool can miss errors or treat a real typo as a valid word in another language. Rewrites can be rejected when terms, deadlines or negation change, but these checks cannot guarantee meaning. Review the diff before replacing.
