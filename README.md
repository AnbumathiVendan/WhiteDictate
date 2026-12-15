# WhiteDictate

Fast, private, on-device macOS voice dictation powered by **local speech models** (`transcribe.cpp` + Apple Metal) or **Apple Built-in Speech**, with optional AI post-processing, Voice Translation, Smart App Profiles, and an editable Markdown Notetaker.

- **Download & Website:** <https://anbumathivendan.github.io/WhiteDictate/>
- **Releases:** <https://github.com/AnbumathiVendan/WhiteDictate/releases>
- **Latest Release:** `v2.0.0` (Apple Silicon macOS 15.0+)

---

## Features

- **Local Speech Models & Apple Built-in Speech (`⌥Q`)**: Run local `.gguf` speech models on Apple Metal or zero-download macOS Speech Recognition, with multilingual spoken-language selection, hold/tap/smart-toggle modes, configurable model unload timing (`1 min` default), and **Paste-Only (Keep Clipboard) / Copy-Only / Paste & Copy** delivery options + **Paste Last Transcript** (`⌃⌥V`).
- **Voice Translation Mode**: Dictate naturally in your spoken language and automatically output clean English (using on-device Whisper translate when AI is Off, or AI for higher accuracy) or translate into Spanish, French, German, Hindi, Tamil, Chinese, Japanese, Korean, Portuguese, Italian, or Arabic.
- **AI-Enhanced Dictation (`⇧⌥Q`) & Smart App Profiles**: Optional app-aware post-processing across **Google Gemini**, **OpenAI**, **Anthropic**, **Groq**, **OpenRouter**, **Mistral**, **DeepSeek**, **Apple Intelligence**, and local **Ollama / LM Studio** servers—complete with multiple backup API keys, automatic 5-minute HTTP `429` cooldown failover, paragraph context before cursor, and **Smart App Profiles** (auto-switch Mail, Slack, Terminal/VS Code, Notes, or any Mac app). API keys are stored encrypted with AES-GCM (`CryptoKit`) on your Mac in `~/Library/Application Support/WhiteDictate/secrets.json` (`0600`).
- **Card, Pill & Sphere Popups + Custom Accent Palette**: Switch floating overlays between **Classic Card**, **Compact Pill**, or **Siri Sphere** with live streaming transcripts, Dark / Light / System themes, and customizable accent colors.
- **Dictionary, Voice Snippets & Auto-Learning**: Define custom spellings/names and voice shortcut expansions, plus optional automatic detection when you manually correct a word after dictating. Password fields (`AXSecureTextField`) are always excluded.
- **Selected-Text Formatting (`⌥1` / `⌥2` / `⌥3`) & Custom Styles**: Highlight text anywhere to clean grammar and remove repetition (`⌥1`), turn rough notes into a structured prompt (`⌥2`), or apply your active Custom Style (`⌥3`).
- **Editable Markdown Notetaker (`⌥N`)**: Capture voice notes with a live floating Markdown preview you can edit right inside the popup before saving (`⌘⏎`) or safely discarding (`⌘⌫`), synced directly to your local `.md` notes folder.
- **Menu Bar Quick Controls & Audio Silence**: Quickly switch Models, AI Provider, Microphone, Popup Style, Spoken Language, and Translation from the menu bar popup, while automatically muting Mac audio during dictation and unmuting afterward.
- **History, WPM & Time Saved, Backups & Global Search**: Transcribe `.wav`, `.m4a`, `.mp3`, or `.mov` files offline, track **WPM** and **Time Saved** stats, jump directly to any preference with sidebar search, and export/import `.json` backups of Dictionary, Styles, Profiles, and settings (API keys are never exported).
- **In-App GitHub Updater**: Checks GitHub Releases automatically or on demand, verifies `.zip.sha256` checksums and bundle ID before replacing the app, and shows a post-update **What's New** changelog.

---

## Installing on macOS

### Option 1: Homebrew (Recommended — skips Gatekeeper prompt)

```bash
brew tap AnbumathiVendan/tap
brew trust anbumathivendan/tap
brew install --cask --no-quarantine whitedictate
```

### Option 2: Direct Download (`.dmg`)

1. Download the latest `WhiteDictate-2.0.0-macOS-arm64.dmg` from the [website](https://anbumathivendan.github.io/WhiteDictate/) or [GitHub Releases](https://github.com/AnbumathiVendan/WhiteDictate/releases).
2. Drag **WhiteDictate.app** into **Applications**.
3. Because public builds are ad-hoc signed without a paid Apple Developer certificate, on first launch either:
   - Right-click `WhiteDictate.app` → **Open**, or run:
     ```bash
     xattr -cr /Applications/WhiteDictate.app
     ```
4. Follow the 6-step Welcome Guide to review Privacy & Terms, pick a local speech model or Apple Built-in Speech, set hotkeys & unload timing, optionally configure AI and Notetaker, grant **Microphone** and **Accessibility** permissions (using the built-in visual guide if needed), and test dictating right inside the Welcome Shortcut test box.
   - *Note on updates:* When WhiteDictate installs an updated unsigned build, macOS may require refreshing the Accessibility toggle—click **Enable** to follow the visual guide.

---

## Building from Source (Apple Silicon macOS)

```bash
git clone --recursive https://github.com/AnbumathiVendan/WhiteDictate.git
cd WhiteDictate
chmod +x WhiteDictate/Scripts/build-transcribe.sh WhiteDictate/build.sh
./WhiteDictate/Scripts/build-transcribe.sh
./WhiteDictate/build.sh --install
```

## Pushing a New Release

1. Update `CFBundleShortVersionString` in `WhiteDictate/Resources/Info.plist` (optional—GitHub Actions also sets it from the tag).
2. Commit your changes and push a version tag:
   ```bash
   git tag v2.0.0
   git push origin main --tags
   ```
GitHub Actions builds the `.dmg`, `.zip`, and `.sha256` checksums, publishes the GitHub Release, and updates the website download metadata automatically.

---

## Privacy, Security & License

- [Privacy Policy](PRIVACY.md) & [Website Privacy Policy](https://anbumathivendan.github.io/WhiteDictate/privacy.html)
- [Security Policy & Vulnerability Reporting](SECURITY.md)
- WhiteDictate source code: [MIT License](LICENSE)
- Inference engine: [`transcribe.cpp`](https://github.com/handy-computer/transcribe.cpp)
- Speech weights are downloaded separately by the user at runtime under each model's respective open license.
