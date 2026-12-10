# WhiteDictate

Fast, private, on-device macOS voice dictation powered by **Parakeet Unified 0.6B** (`transcribe.cpp` + Apple Metal), with optional AI post-processing and a Markdown Notetaker.

- **Download & Website:** <https://anbumathivendan.github.io/WhiteDictate/>
- **Releases:** <https://github.com/AnbumathiVendan/WhiteDictate/releases>

---

## Features

- **Live On-Device Dictation**: Hold or tap a global hotkey (default `⌥Q`, customizable to any combo including Hyper) for real-time floating transcript preview and smart auto-paste—only when a text field is focused.
- **Monochrome Frosted Floating Dock**: Minimal black-and-white glass overlay with live waveform bars, timer, and instant Done/Cancel controls.
- **Model Manager**: One-click GGUF model downloads (Parakeet Unified EN 0.6B, Nemotron Labs Unified ASR 0.6B, Moonshine Streaming) or bring your own `.gguf` model.
- **AI Post-Processing**: Connect **Google Gemini**, **OpenAI**, **Anthropic**, **Apple Intelligence**, or local servers (**Ollama** / **LM Studio**) with custom prompt injection and Custom Words preservation. API keys stay locally on your Mac in `~/Library/Application Support/WhiteDictate/secrets.json` (`0600`).
- **Markdown Notetaker**: Dedicated toggle hotkey (`⌥N`) records voice notes directly into Markdown (`.md`) files in your chosen folder.
- **Audio File Transcription & History**: Drag and drop `.wav`, `.m4a`, `.mp3`, or `.mov` files for offline transcription, with playback/copy/search history.
- **In-App GitHub Updater**: Checks GitHub Releases automatically or on demand, verifies `.sha256` checksums, replaces the app bundle, and relaunches.

---

## Installing on macOS

1. Download `WhiteDictate-macOS-arm64.dmg` from the [website](https://anbumathivendan.github.io/WhiteDictate/) or [GitHub Releases](https://github.com/AnbumathiVendan/WhiteDictate/releases).
2. Drag **WhiteDictate.app** into **Applications**.
3. Because public builds are ad-hoc signed without a paid Apple Developer certificate, on first launch either:
   - Right-click `WhiteDictate.app` → **Open**, or run:
     ```bash
     xattr -cr /Applications/WhiteDictate.app
     ```
4. Complete the 3-step Welcome Guide to download the Parakeet model, choose your hotkey, and grant **Microphone** and **Accessibility** permissions.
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
