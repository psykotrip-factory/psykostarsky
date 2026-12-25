# PsykoStarsky

**By Psykotrip Factory** — A universal **iPhone & iPadOS** voice & vision AI agent forked and heavily modified from [Stardive](https://github.com/DanielOu1208/stardive) (by Daniel Ou, Apache 2.0) and [iCTRL](https://github.com/OpenMinis/iCTRL) (Apache 2.0).

## What's New in PsykoStarsky

- **Universal iPhone & iPadOS app (`TARGETED_DEVICE_FAMILY = 1,2`)**: adaptive compact header for iPhone and spacious Split View / multi-orientation layout for iPad Pro, with `iCTRL` `XCUICoordinate` + keyboard (`kbBefore`) stability fixes.
- **Native PsykoStarsky & Psykotrip Factory branding**: renamed display name (`PsykoStarsky`), custom `PSY>KOTRIP FACTORY` AppIcon (`1024×1024`) and in-app chrome badge, updated Widgets / Live Activity, Siri shortcuts, and device-aware UI strings.
- **Native text Chat mode**: chronological user/agent message bubbles with auto-scroll, copyable text, and clear button — starts mic-free when typing from idle, or mixes seamlessly with voice inside an active `Talk` session.
- **Precision Mix & Audio Control Skill (`GarageBandMixSkill`)**: adds native `drag`, `double_tap` (reset fader/pan/EQ to `0 dB`/center), and `long_press` (context menus) wired to `iCTRL`, conditional GarageBand prompt injection (zero latency cost on other apps), `[WxH]` slider geometry hints, closed-loop calibrated tweaks, safety confirmations before Record/Delete, and sharper (`0.52`) JPEG capture inside GarageBand.
- **Anti-echo & Audio Routing**: `isEchoGated` prevents self-interruption loops; native Bluetooth / AirPlay output route picker (`AudioRoutePicker`).
- **Neural TTS**: OpenRouter TTS support with **Fish Audio S3 Pro (`:free`)**, ElevenLabs, Gemini TTS, and offline Apple `AVSpeechSynthesizer` fallback.
- **4 Action Model Modes**:
  1. **Automatic** — OpenRouter cloud (`deepseek/deepseek-v4.1-flash-1214` → `anthropic/claude-haiku-5.5` fallback).
  2. **Free Router Only** — Strictly free OpenRouter models (`openrouter/free` → `google/gemma-4-26b-a4b-it:free`), **no paid fallback**, auto-switches TTS to free Fish Audio S3 Pro.
  3. **Local (Mac / LAN / Tailscale)** — Zero internet, zero cloud API key; connects to **LM Studio** or **Ollama** on your Mac via the included subnet-restricted bridge (`tools/stardive_local_bridge.py`).
  4. **On-Device (iPhone / iPad · Airplane Mode)** — Embedded **`llama.xcframework` (Metal GPU + `mtmd`)** with on-demand download of `SmolVLM-500M-Instruct-Q8_0` (`~546 MB`, stored in `Documents/OnDeviceModels`, not bundled in the IPA).

## Setup & Build

1. **Install prerequisites**: Xcode (iOS 26 SDK), [`xcodegen`](https://github.com/yonaskolb/XcodeGen), and an Apple Developer Team.
2. **Fetch `llama.xcframework` (required for On-Device mode)**:
   ```bash
   ./tools/fetch_llama.sh
   ```
3. **Configure signing**:
   ```bash
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   # Edit Config/Local.xcconfig with your own STARDIVE_BUNDLE_PREFIX and DEVELOPMENT_TEAM
   ```
4. **Generate & build**:
   ```bash
   xcodegen generate
   xcodebuild -project Stardive.xcodeproj -scheme Stardive -destination "id=<YOUR_IPHONE_OR_IPAD_UDID>" -allowProvisioningUpdates build
   ```
5. **(Optional) Local Mac LAN bridge**:
   ```bash
   python3 tools/stardive_local_bridge.py
   # Exposes :1235 -> LM Studio (127.0.0.1:1234) and :11436 -> Ollama bridge (127.0.0.1:11435)
   # Restricted to loopback, RFC1918 LAN, link-local, and Tailscale CGNAT (100.64.0.0/10).
   ```

## License & Attribution

Licensed under the **Apache License 2.0** (see `LICENSE` and `NOTICE`).
Original projects:
- **Stardive** — © 2026 Daniel Ou (`https://github.com/DanielOu1208/stardive`)
- **iCTRL** — © OpenMinis contributors (`https://github.com/OpenMinis/iCTRL`, see `vendor/VENDORED.md`)
- **llama.cpp** — downloaded separately via `tools/fetch_llama.sh` (`https://github.com/ggml-org/llama.cpp`)

> All API keys are stored strictly in the iPadOS Keychain; no secrets, signing teams, or personal IPs are committed in this repository.
