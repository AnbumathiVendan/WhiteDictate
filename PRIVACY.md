# WhiteDictate Privacy Policy

**Last Updated:** December 2026

WhiteDictate is open-source macOS software distributed under the MIT License by Anbumathi Vendan (`AnbumathiVendan/WhiteDictate`). We do not operate user accounts, analytics servers, advertising SDKs, or telemetry pipelines.

## 1. What Stays Strictly Local on Your Mac

By default, WhiteDictate processes your speech on-device and stores your data exclusively on your Mac:

- **Microphone Audio:** When using a local `.gguf` speech model (`transcribe.cpp` + Apple Metal), raw audio is processed in memory on your Mac and is never uploaded to any external server.
- **Saved Recordings (Optional):** If **Save WAV Audio Recordings** is enabled in Settings, `.wav` clips are stored locally in `~/Library/Application Support/WhiteDictate/recordings/` (`0700` directory, `0600` files). You can prune to the last 5 or delete all recordings anytime.
- **Transcription History:** Stored locally in an encrypted-user-space SQLite database (`~/Library/Application Support/WhiteDictate/history.db`, `0600`).
- **Markdown Notes:** Stored locally in the folder you explicitly select in Notetaker Settings.
- **Settings & Dictionary:** Stored locally in `~/Library/Application Support/WhiteDictate/settings.json` (`0600`).
- **API Keys:** Encrypted at rest using AES-GCM (`CryptoKit`) in `~/Library/Application Support/WhiteDictate/secrets.json` (`0600` permissions inside a `0700` directory). Your keys are never committed, collected, or transmitted to the WhiteDictate author.

## 2. Optional Features That Send Data Off-Device

WhiteDictate only initiates external network requests when you explicitly choose or enable the following features:

1. **Cloud AI Post-Processing (Opt-In):**
   - If you select a cloud AI provider (**Google Gemini**, **OpenAI**, **Anthropic**, **Groq**, **OpenRouter**, **Mistral**, or **DeepSeek**) and trigger AI Dictation (`⇧⌥Q`), Notetaker AI formatting, Selected-Text Transform (`⌥1`–`⌥3`), or Test Connection, WhiteDictate sends your transcribed/selected text—plus custom vocabulary, active app category hint, and (if **Include Preceding Paragraph Context** is enabled) up to 260 characters immediately before your cursor—directly over HTTPS to your selected AI provider.
   - Data sent to third-party AI providers is governed by that provider's own Privacy Policy and Terms of Service.
   - To keep all AI processing on-device, use **Off**, **Apple Intelligence (On-Device)**, or a local **Ollama / LM Studio** server on `localhost`.

2. **Apple Built-in Speech Recognition (Opt-In):**
   - If you choose **Apple Built-in Speech (macOS)** in Models, speech recognition uses Apple's macOS `Speech` framework (`SFSpeechRecognizer`), which is governed by Apple's Privacy Policy and your macOS Dictation/Siri settings (macOS may process audio on Apple servers depending on language and device settings).

3. **Model Downloads (Opt-In):**
   - Downloading catalog `.gguf` models connects to Hugging Face (`huggingface.co`) over HTTPS. Custom model URLs are restricted to `https://`.

4. **Software Update Checks:**
   - When enabled, WhiteDictate checks `api.github.com` / `github.com` for public releases of `AnbumathiVendan/WhiteDictate`. Downloads are restricted to HTTPS GitHub domains, require a valid `.sha256` checksum match, and verify the bundle identifier before installing.

## 3. macOS Permissions & Password Field Protection

- **Microphone:** Used solely to capture audio during an active dictation, note session, or audio check.
- **Accessibility:** Used to listen for your global hotkeys, check whether an editable text field is focused, simulate `Cmd+C` / `Cmd+V` delivery, and optionally read preceding paragraph context before the cursor.
- **Password Fields Excluded:** WhiteDictate explicitly ignores `AXSecureTextField` (macOS password fields) so it does not capture preceding text, read selections, or auto-paste into password prompts.

## 4. Risks, Accuracy & Limitation of Liability

- Automated speech-to-text and AI text rewriting can mishear words, omit details, or alter phrasing. **Always review transcribed or AI-formatted text before sending emails, executing commands, or relying on it for critical, medical, legal, or financial decisions.**
- Do not dictate passwords, private keys, or sensitive confidential records while using third-party Cloud AI providers.
- WhiteDictate is provided **"AS IS"**, without warranty of any kind, under the terms of the [MIT License](LICENSE).

## 5. Deleting Your Data

You can delete all local transcripts, recordings, notes, or API keys at any time from **General → Privacy, Security & Legal** inside WhiteDictate, or by deleting `~/Library/Application Support/WhiteDictate/`.
