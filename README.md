<p align="center"><img src="docs/images/icon.png" alt="Lineright icon: three colored lines and a green check" width="112"></p>
<h1 align="center">Lineright</h1>
<p align="center"><strong>Corrects English and Portuguese as you type, in the Mac apps you already use.<br>Your text never leaves your Mac.</strong></p>
<p align="center">
  <a href="https://github.com/VitorFerraz/Lineright/releases/latest/download/Lineright.dmg"><img src="https://img.shields.io/badge/Download_for_Mac-0B7350?style=for-the-badge&logo=apple&logoColor=white" alt="Download Lineright for Mac" height="40"></a>
</p>
<p align="center">Free and open source · Apple silicon · macOS 14 or later · <a href="README.pt-BR.md">Leia em português</a></p>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/fix-en-dark.gif">
  <img src="docs/images/fix-en-light.gif" alt="Lineright underlines two mistakes in a sentence. A click on each one opens a card, and Accept fixes the text." width="780">
</picture>
</p>

## What it does

- **Underlines mistakes where you write.** Mail, Notes, Chrome, Slack and most other apps with a text field. Click a word, press Accept.
- **Understands both languages in the same text.** It picks English or Brazilian Portuguese sentence by sentence, so “O deploy foi adiado” is not a mistake.
- **Works offline.** After the first download, checking needs no internet and no account.
- **Rewrites, if you want it to.** An optional AI model makes a passage more natural, professional, concise or friendly. It runs on your Mac too, and nothing changes until you approve it.

<table>
<tr>
<td width="50%" align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-en-dark.png">
  <img src="docs/images/review-en-light.png" alt="The review panel lists three suggestions, with filters for spelling, grammar and style." width="420">
</picture>
<br><strong>Review everything at once</strong><br>Control-Option-R
</td>
<td width="50%" align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/rewrite-en-dark.png">
  <img src="docs/images/rewrite-en-light.png" alt="The rewrite panel compares the original sentence with a more concise version." width="420">
</picture>
<br><strong>Compare before you replace</strong><br>With the optional AI model
</td>
</tr>
</table>

## Install

**1. Download and drag.** Open [Lineright.dmg](https://github.com/VitorFerraz/Lineright/releases/latest/download/Lineright.dmg) and drag Lineright to Applications.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/install-1-en-dark.png">
  <img src="docs/images/install-1-en-light.png" alt="Drag the Lineright icon to the Applications folder." width="420">
</picture>

**2. Allow the first launch.** Lineright isn't verified by Apple yet, because that needs a paid developer account. macOS blocks it the first time:

1. Open Lineright from Applications. When macOS says it can't verify the app, click **Done**, not Move to Trash.
2. Open **System Settings > Privacy & Security** and scroll down to Security.
3. Click **Open Anyway** and confirm. The button disappears about an hour after the block. If it's gone, open Lineright again.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/install-2-en-dark.png">
  <img src="docs/images/install-2-en-light.png" alt="In Privacy & Security, the Open Anyway button beside the message about Lineright." width="420">
</picture>

To check the file first, compare its SHA-256 with the one on the [release page](https://github.com/VitorFerraz/Lineright/releases/latest): `shasum -a 256 ~/Downloads/Lineright.dmg`

**3. Follow the setup.** Allow Accessibility, which lets Lineright read and fix the text field you're in, and download the checker. The AI model is optional.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/setup-en-dark.png">
  <img src="docs/images/setup-en-light.png" alt="The setup window: Accessibility is allowed, the checker is downloading, and AI rewriting is optional." width="420">
</picture>

Lineright lives in the menu bar, near the clock. It has no Dock icon.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/how-it-works-en-dark.svg">
  <img src="docs/images/how-it-works-en-light.svg" alt="Diagram. On your Mac: the app you write in, the field reader, the checker, the underlines and the optional writing model. GitHub and Hugging Face only supply downloads." width="900">
</picture>

[Open the interactive diagram](https://vitorferraz.github.io/Lineright/how-it-works.html), made with [Archify](https://github.com/tt-a1i/archify).

## Privacy

Lineright has no server, no account and no analytics. It connects to the internet only for these:

| When | Where | What for |
|---|---|---|
| Once, during setup | GitHub | The checker, 111 MB |
| Only if you ask | Hugging Face | The AI model, 2.6 GB |
| Once a day, and you can turn it off in the menu | GitHub | The number of the latest version |
| Only when you choose Update in the menu | GitHub | The new version of Lineright, about 6 MB |

- None of these requests contains your text.
- Fields that macOS marks as password or search are never read, and a password field stays off after you choose to show the password. Fields whose name suggests a password, card number, code or login are skipped too, but a password shown in a field with no such name may not be recognized. Terminals, code editors and password managers start turned off.
- The log in `~/Library/Logs/Lineright.log` records text lengths and rule names, never the text.

## Updates

When there is a new version, the menu shows **Update to** and its number. One click downloads it, replaces the app and opens it again. Lineright installs it only if it was signed with the same certificate as the version you have. If the new version doesn't open, the previous one comes back.

From version 1.0.2 or earlier, [install the new version by hand](#install) once more.

## Shortcuts

| Keys | Action |
|---|---|
| Control-Option-G | Suggestion at the cursor |
| Control-Option-R | Review the text, or rewrite the selection |
| Esc | Close |

## Limits

- **Apple silicon only** (M1 or later).
- **Tested by hand only on macOS 27.** It is built for macOS 14 and later, but older versions may have problems. [Tell us](https://github.com/VitorFerraz/Lineright/issues) if you find one.
- Apps that draw their own text without macOS Accessibility, such as some games and design tools, can't be checked.
- No checker is perfect. It can miss mistakes, and the AI can change your meaning, so read before you accept.

## Uninstall

Quit Lineright from the menu bar and move it to the Trash. To remove the checker, the model and the settings too, delete `~/Library/Application Support/Lineright` and `~/Library/Preferences/io.github.vitorferraz.lineright.plist`.

## Build it yourself

You need Apple silicon and Xcode with the Metal toolchain.

```bash
git clone https://github.com/VitorFerraz/Lineright.git
cd Lineright/App
swift test
scripts/build-app.sh
open build/Lineright.app
```

The [developer guide](App/README.md) explains the code, and [DESIGN.md](DESIGN.md) the colors, icons and motion.

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icons-dark.gif">
  <img src="docs/images/icons-light.gif" alt="Twelve of the app icons, each with its own short animation." width="560">
</picture>
</p>

## Credits

Lineright stands on [LanguageTool](https://languagetool.org), [Eclipse Temurin](https://adoptium.net), [MLX](https://github.com/ml-explore/mlx-swift), [Gemma](https://ai.google.dev/gemma) and [Lucide](https://lucide.dev). It is an independent project, not made or endorsed by them. See [all licenses](THIRD-PARTY-NOTICES.md).

Lineright's own code is under the [MIT License](LICENSE).
