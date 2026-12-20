### What's New in WhiteDictate v2.5.0

- **Voice Isolation (General)**: Added an optional **Voice Isolation** toggle in **General** using local DSP filtering, spectral noise suppression, pause gating, vocal presence shaping, and adaptive speech gain to reduce steady fan/AC background noise while keeping speech clear for decoding.
- **macOS 27.3+ Accessibility & Privacy Settings Fix**: Calls `AXIsProcessTrustedWithOptions` so macOS registers **WhiteDictate** in Accessibility automatically (even on macOS builds without `+` / `-` buttons), and opens `com.apple.settings.PrivacySecurity.extension` Privacy panes directly with legacy fallback across Accessibility, Microphone, and System Audio prompts.
- **Untouched System Volume**: Removed automatic system muting during dictation so built-in speakers and Bluetooth headsets keep your exact audio volume intact.
