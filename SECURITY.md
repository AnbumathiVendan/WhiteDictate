# Security Policy & Architecture

## Local Storage & Permissions

- Application data is stored per-user in `~/Library/Application Support/WhiteDictate/` (`0700` directory permissions).
- Settings (`settings.json`), SQLite history (`history.db`), saved `.wav` recordings, and encrypted secrets (`secrets.json`) are restricted to `0600` (owner read/write only).
- Cloud AI API keys are encrypted at rest with AES-GCM (`CryptoKit`) in `secrets.json` alongside a `0600` per-installation key file (`.secrets.key`) so keys are never stored in plaintext while avoiding macOS Keychain prompts across unsigned updates.

## Network & Transport Security

- Cloud AI calls, model downloads, and GitHub update checks enforce HTTPS (`https://`).
- Local AI endpoints (`Ollama` / `LM Studio`) only allow unencrypted `http://` for loopback hosts (`localhost`, `127.0.0.1`, `::1`); remote custom endpoints must use `https://`.
- Software updates strictly validate HTTPS GitHub hosts, verify the published `.sha256` archive checksum before extraction, and confirm `CFBundleIdentifier == com.anbu.whitedictate` before replacing the app bundle.

## Accessibility & Password Field Safeguards

- macOS `AXSecureTextField` elements are explicitly excluded from Accessibility context capture (`captureFocusedTextContext`), manual edit watching (`readTextValue`), selected-text copying (`captureSelectedText`), and auto-paste target checks (`isEditableTextFocused`).

## Code Signing Status

Public open-source releases of WhiteDictate are currently **ad-hoc signed** without a paid Apple Developer ID certificate. Users must review release checksums and clear quarantine (`xattr -cr`) only on official releases from `https://github.com/AnbumathiVendan/WhiteDictate/releases`.

## Reporting a Vulnerability

If you discover a security or privacy issue, please report it privately via GitHub Security Advisories on `AnbumathiVendan/WhiteDictate` or open a minimal issue without posting sensitive credentials.
