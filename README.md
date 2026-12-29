# PsykoStarsky

<p>
  <a href="https://github.com/psykotrip-factory/psykostarsky/releases/latest"><img src="https://img.shields.io/github/v/release/psykotrip-factory/psykostarsky?style=flat-square&label=release&color=00f0ff" alt="Latest GitHub release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-8b5cf6?style=flat-square" alt="License: Apache 2.0"></a>
  <img src="https://img.shields.io/badge/platform-iPhone%20%26%20iPadOS-ff2ea6?style=flat-square" alt="iPhone & iPadOS">
  <a href="https://psykotrip-factory.github.io/psykostarsky/"><img src="https://img.shields.io/badge/site-GitHub%20Pages-1fe4a3?style=flat-square" alt="Live Site"></a>
  <a href="https://youtu.be/m0kHDl_-8bU"><img src="https://img.shields.io/badge/demo-YouTube-ff0000?style=flat-square&logo=youtube&logoColor=white" alt="YouTube Demo"></a>
  <a href="https://github.com/psykotrip-factory/psykostarsky/stargazers"><img src="https://img.shields.io/github/stars/psykotrip-factory/psykostarsky?style=flat-square&color=ffbb2e" alt="GitHub Stars"></a>
</p>

**By Psykotrip Factory** — A universal **iPhone & iPadOS** voice, vision & chat AI agent (open-source alternative / fork heavily modified from [Stardive](https://github.com/DanielOu1208/stardive) by Daniel Ou, Apache 2.0, and [iCTRL](https://github.com/OpenMinis/iCTRL), Apache 2.0).

🌐 **Website:** https://psykotrip-factory.github.io/psykostarsky/ · ▶ **Live Demo:** https://youtu.be/m0kHDl_-8bU · 𝕏 **Updates:** https://x.com/psykotripFactor · 📸 **IG:** https://www.instagram.com/psykotripman/

## What's New in PsykoStarsky

- **Universal iPhone & iPadOS app (`TARGETED_DEVICE_FAMILY = 1,2`)**: adaptive compact header for iPhone and spacious Split View / multi-orientation layout for iPad Pro, with `iCTRL` `XCUICoordinate` + keyboard (`kbBefore`) stability fixes.
- **Native PsykoStarsky & Psykotrip Factory branding**: renamed display name (`PsykoStarsky`), custom `PSY>KOTRIP FACTORY` AppIcon (`1024×1024`) and in-app chrome badge, updated Widgets / Live Activity, Siri shortcuts, and device-aware UI strings.
- **Psykotrip neon studio interface**: breathing aurora background, subtle synth grid, audio-reactive `PsykoOrb`, 20-bar spectrum visualizer, quick-action chips (`Mix -3 dB`, `Solo batterie`, `Obsidian`, `Notes`), neon `TALK`/`STOP` controls, and smooth chat bubbles.
- **Native text Chat mode**: chronological user/agent message bubbles with auto-scroll, copyable text, and clear button — starts mic-free when typing from idle, or mixes seamlessly with voice inside an active `Talk` session.
- **Precision Mix & Audio Control Skill (`GarageBandMixSkill`)**: adds native `drag`, `double_tap` (reset fader/pan/EQ to `0 dB`/center), and `long_press` (context menus) wired to `iCTRL`, conditional GarageBand prompt injection (zero latency cost on other apps), `[WxH]` slider geometry hints, closed-loop calibrated tweaks, safety confirmations before Record/Delete, tuned (`0.35`) JPEG capture inside GarageBand, and a `< 800 B` / `≤ 16×16` blind-capture guard.
- **Predictive mode & low-latency voice**: `startsWhileSpeaking` predictive kickoff, safer `FastSettling` (`0.45 s`, disabled by default to avoid reading mid-animation), `0.7 s` Apple Speech endpoint silence, buffer-copy capture safety, `SFSpeechRecognizer` started before mic tap, `.default` `AVAudioSession` startup (no `.voiceChat` DSP delay), mic recovery backoff, and an echo-gate failsafe timeout so the microphone never stays muted.
- **Hardened `iCTRL` runner & queue safety**: detects & retries literal all-black frames (`16×16` downsample check + `black_frame` metadata), propagates `Not authorized` errors clearly, clamps infinite/NaN element frames, never piles `page_source` retries onto a wedged serial UI queue, waits once on queued screenshots, maps URL-scheme failures to real bundle IDs, rejects unrelated App Store matches, and extracts the exact leaf signing cert SHA-1 (`--generate-entitlement-der`) in `vendor/iCTRL/Makefile`.
- **Resilient action loop & OpenRouter routing**: `allow_fallbacks: true` on pinned provider tags (prevents HTTP 404 hard fails when a tag is renamed/down), longer preset timeouts (`12–15 s`), relaxed anti-loop guard (4 identical actions / 3× oscillation), `maxActions = 25` / `maxModelCalls = 12`, automatic one-time migration clearing stale provider tags/efforts, `300 s` idle auto-stop watchdog, and hyphen/compact action-line aliases (`tap-xy`, `double-tap`, `long-press`).
- **Lean, lower-GPU SwiftUI UI**: replaces 3 live 90 px Gaussian blurs with throttled `RadialGradient` auras (6 fps, paused when idle), moves the static synth grid outside `TimelineView`, and pauses the spectrum visualizer when silent.
- **Obsidian Vault bridge (`ObsidianClient`)**: token-authenticated Keychain-backed HTTP client (`http://YOUR_MAC_IP:11440`) for instant zero-token voice/chat commands (`obsidian status`, `obsidian cherche …`, `obsidian lis …`, `obsidian note …`).
- **Anti-echo & Audio Routing**: `isEchoGated` prevents self-interruption loops; native Bluetooth / AirPlay output route picker (`AudioRoutePicker`).
- **Neural TTS**: OpenRouter TTS support with **Fish Audio S3 Pro (`:free`)**, ElevenLabs, Gemini TTS, and offline Apple `AVSpeechSynthesizer` fallback.
- **4 Action Model Modes**:
  1. **Automatic** — OpenRouter cloud (fast primary + `gemini-3.5-flash-lite` fallback with `allow_fallbacks: true`; pick any vision model in-app from the live OpenRouter catalog, e.g. `z-ai/glm-5.3-flash`).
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
5. **(Optional) Local Mac bridge**:
   ```bash
   # Loopback only (default): Mac-local apps only.
   python3 tools/stardive_local_bridge.py

   # For an iPhone/iPad on the same Wi-Fi or Tailscale, opt in explicitly:
   python3 tools/stardive_local_bridge.py --lan
   # --lan prints a generated bearer token at startup.
   # Paste it in the app: Action Model → Local Server → Token du pont local.
   # You can also supply a fixed token with PSYKO_BRIDGE_TOKEN or --token.

   # Ports: :1235 -> LM Studio (127.0.0.1:1234), :11436 -> Ollama bridge (127.0.0.1:11435)
   # LAN clients are limited to loopback, RFC1918, link-local and Tailscale CGNAT (100.64.0.0/10).
   ```

## License & Attribution

Licensed under the **Apache License 2.0** (see `LICENSE` and `NOTICE`).
Original projects:
- **Stardive** — © 2026 Daniel Ou (`https://github.com/DanielOu1208/stardive`)
- **iCTRL** — © OpenMinis contributors (`https://github.com/OpenMinis/iCTRL`, see `vendor/VENDORED.md`)
- **llama.cpp** — downloaded separately via `tools/fetch_llama.sh` (`https://github.com/ggml-org/llama.cpp`)

> This public repository ships the **lightweight, generic edition** (no personal setup, private plugins, custom bot profiles, signing teams, API keys, or LAN/Tailscale addresses). All API keys stay strictly in the iOS/iPadOS Keychain.
