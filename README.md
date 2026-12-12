# WhiteDictate

Fast, private, on-device macOS voice dictation powered by **Parakeet Unified 0.6B** (`transcribe.cpp` + Apple Metal), with optional AI post-processing and a Markdown Notetaker.

- **Download & Website:** <https://anbumathivendan.github.io/WhiteDictate/>
- **Releases:** <https://github.com/AnbumathiVendan/WhiteDictate/releases>

---

## Features

- **Live On-Device Dictation (`⌥Q` or Hyper)**: Hold, tap, or smart-toggle local dictation with zero AI alterations, configurable model unload timing (1m default), subtle recording sound cues, and smart text-field auto-paste.
- **AI-Enhanced Dictation (`⇧⌥Q`)**: App-aware AI post-processing for **Google Gemini**, **OpenAI**, **Anthropic**, **Apple Intelligence**, or local **Ollama / LM Studio** servers with custom prompt injection, Voice Snippets, and Custom Words preservation. API keys stay locally on your Mac in `~/Library/Application Support/WhiteDictate/secrets.json` (`0600`).
- **Selected-Text Formatting (`⌥1` / `⌥2` / `⌥3`) & Custom Styles**: Highlight text anywhere to clean grammar/dedupe (`⌥1`), convert to prompt format (`⌥2`), or apply your active Custom Style (`⌥3`).
- **Markdown Notetaker (`⌥N`)**: Hold, tap, or smart-toggle voice note capture with an editable floating Markdown preview (`⌘⏎` Save / `⌘⌫` Discard confirmation) and searchable local `.md` storage.
- **Audio Silence & Menu Bar Mic Switcher**: Automatically mutes Mac output audio while dictating and unmutes when finished, with quick microphone switching from the menu bar popup.
- **Audio File Transcription, History & Usage Stats**: Drop `.wav`, `.m4a`, `.mp3`, or `.mov` files for offline transcription, re-polish past entries with AI, and view total words dictated and speaking time.
- **In-App GitHub Updater**: Checks GitHub Releases automatically or on demand, verifies `.sha256` checksums, replaces the app bundle, and relaunches.

---

## Installing on macOS

1. Download the latest `WhiteDictate-<version>-macOS-arm64.dmg` from the [website](https://anbumathivendan.github.io/WhiteDictate/) or [GitHub Releases](https://github.com/AnbumathiVendan/WhiteDictate/releases).
2. Drag **WhiteDictate.app** into **Applications**.
3. Because public builds are ad-hoc signed without a paid Apple Developer certificate, on first launch either:
   - Right-click `WhiteDictate.app` → **Open**, or run:
     ```bash
     xattr -cr /Applications/WhiteDictate.app
     ```
4. Complete the 5-step Welcome Guide to download the Parakeet model, choose your shortcuts & unload timing, optionally configure AI and Notetaker, and grant **Microphone** and **Accessibility** permissions.
   - *Note on updates:* When WhiteDictate installs a new unsigned update, macOS resets Accessibility permission for the updated binary and prompts you to re-enable Accessibility on relaunch.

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
   git tag v1.1.0
   git push origin main --tags
   ```
GitHub Actions builds the `.dmg`, `.zip`, and `.sha256` checksums and publishes the release automatically—users' apps will detect and install the update from **General → Check for Updates** (or automatically on launch).

---

## License & Third-Party Notices

- WhiteDictate source code: [MIT License](LICENSE)
- Inference engine: [`transcribe.cpp`](https://github.com/handy-computer/transcribe.cpp)
- Speech weights are downloaded separately by the user at runtime under each model's respective open license.
