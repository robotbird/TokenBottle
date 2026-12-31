<a id="readme-top"></a>

<div align="center">

<img src="brand/TokenBottle.png" alt="TokenBottle logo" width="120" height="120">

# TokenBottle

**Your AI coding quota, poured into test tubes and bottles — the liquid level is what's left, the bubbles are what you're spending. Native macOS, Metal-rendered, never steals focus.**

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B_Tahoe-000000.svg?logo=apple&logoColor=white)](#-requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138.svg?logo=swift&logoColor=white)](https://swift.org)
[![Metal](https://img.shields.io/badge/Metal-runtime%20compiled%20shaders-F05138.svg)](app/Sources/Shaders/Liquid.metal)
[![Build](https://img.shields.io/badge/build-swiftc%20·%20CLT%20·%20no%20Xcode-339933.svg)](app/build.sh)
[![Version](https://img.shields.io/badge/version-0.1.0-blue.svg)](app/Info.plist)

[Quick Start](#-quick-start) · [Features](#-features) · [Supported Accounts](#-supported-accounts) · [Architecture](#-architecture) · [Design Docs](docs/PRD.md)

**English** | [简体中文](README.zh-CN.md)

</div>

https://github.com/user-attachments/assets/cdc0062e-00a3-4aa1-b3fb-e347813c90f2

<p align="center"><sub>Watch the liquid slosh as you drag a bottle and the level drop as you use your quota.</sub></p>

## ✨ Features

- 🧪 **Test tubes & bottles** — a Metal shader draws every pixel: borosilicate glass, meniscus, bubbles, vortex, graduation marks, cork, and a floating vendor logo; readable on light and dark desktops alike
- 📉 **Level = remaining quota** — the 5-hour rolling window is the main level; the weekly window and reset countdown sit on the HUD's second line; refills automatically when the window resets
- 🫧 **Spending you can feel** — local usage events drive the drain animation in real time; the bigger the spend, the stronger the vortex and bubbles; drag the panel and the liquid sloshes with the acceleration
- 🔌 **Four subscription accounts** — Zhipu Coding Plan · ChatGPT/Codex · Kimi Code · Claude subscription; use N providers, get N bottles on your desk
- 🗂 **Knows what you use** — scans local Claude Code / Codex / pi-agent logs and config in the background, ~300 ms, pre-checks whatever it finds
- 🪄 **Three-step onboarding, 30 seconds** — only asks for the one key it couldn't find; "Verify & Save" never stores a bad key; check a provider and its bottle appears instantly
- ⚙️ **Liquid Glass settings** — General / Containers / Accounts tabs; every change applies live, no restart
- 🕶 **Zero interruption** — `LSUIElement` (no Dock icon) and a `.nonactivating` panel that never pulls focus from your terminal; position remembered per screen
- 🔒 **Privacy first** — never reads conversation content, never uploads data; keys stored `0600` on disk; network calls go only to the vendor's quota endpoint
- 🌐 **English & Simplified Chinese** — follow the system or switch manually, takes effect immediately
- ⚡ **Lightweight** — shader p50 < 0.1 ms per container, 30 fps idle / 60 fps active, < 0.3 ms CPU per frame

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

<details open>
<summary><b>📖 Table of Contents</b></summary>

- [✨ Features](#-features)
- [🖼️ Screenshots](#-screenshots)
- [📦 Requirements](#-requirements)
- [🚀 Quick Start](#-quick-start)
- [🧪 Supported Accounts](#-supported-accounts)
- [📖 Usage](#-usage)
- [🧱 Architecture](#-architecture)
- [🛠 Development](#-development)
- [📊 Performance](#-performance)
- [🗂 Repository Layout](#-repository-layout)
- [🧭 Roadmap](#-roadmap)
- [🤝 Contributing](#-contributing)

</details>

## 🖼️ Screenshots

<div align="center">
  <img src="screenshot/containers-dark.png" width="820" alt="TokenBottle — test tube and bottle: idle, low level, sloshing while dragged" />
  <p><sub>Actual offscreen output of the shader: Zhipu Coding Plan tube · ChatGPT/Codex bottle · low level · surface tilted mid-drag</sub></p>
</div>

<div align="center">
  <img src="screenshot/containers-light.png" width="760" alt="TokenBottle — light desktop" />
  <br /><br />
  <img src="screenshot/tube-and-bottle.png" width="420" alt="TokenBottle — tube and bottle" />
</div>

| Hover HUD | Context menu | Settings |
|---|---|---|
| Remaining % · reset countdown<br/>Weekly remaining · tokens today | Change vessel · Size · Settings…<br/>Rerun onboarding · Remove · Quit | General / Containers / Accounts<br/>Liquid Glass, no title bar |

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 📦 Requirements

- [macOS](https://www.apple.com/macos/) **26 Tahoe or later** (Liquid Glass baseline)
- **Apple Silicon** (build target `arm64-apple-macos26.0`)
- **Command Line Tools** (Swift 6.3 `swiftc`) — **no Xcode needed**; the Metal shader is compiled at runtime
- The build script defaults to `MacOSX26.5.sdk`; for another SDK: `SDK=<path> ./build.sh`

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🚀 Quick Start

```bash
cd app
./build.sh            # → build/TokenBottle.app (~3.4 MB, a few seconds)
./build.sh --run      # build and launch
```

The first launch opens a **three-step onboarding**:

1. **Welcome** — what this is, and the privacy promise.
2. **Which do you use?** — auto-detects local Claude Code / Codex / pi-agent; one row per provider with matches pre-checked. Paste a key inline where one is needed → **Verify & Save** (invalid keys are never stored; offline you can "Save anyway"). Check a provider and its bottle appears on the desktop instantly.
3. **Done** — pick a size and glance at the left edge of your screen.

Nothing detected? Skip — two default bottles appear as an entry point. Onboarding shows once; replay it any time via **right-click a container → Settings… → General → Rerun onboarding**.

### Copying to another Mac

Don't send the `.app` directly (chat apps strip the executable bit; AirDrop adds a quarantine flag that trips Gatekeeper). Use:

```bash
./build.sh --zip                           # → build/TokenBottle-macOS.zip (ditto, install.sh included)
# On the target Mac, after unzipping:
bash TokenBottle/install.sh                # checks macOS ≥ 26 → copies to /Applications → fixes permissions → clears quarantine → re-signs → launches
```

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🧪 Supported Accounts

This release targets **subscription accounts with a 5-hour rolling window plus a weekly window** — so the level has a single meaning: `level = 1 − used %`.

| Account | Quota source | Key | Default look | Usage routing |
|---|---|---|---|---|
| **Zhipu Coding Plan** | `GET {host}/api/monitor/usage/quota/limit`, every 2 min + after local events + at reset; China `open.bigmodel.cn` / Global `api.z.ai` | Entered by the user, or env `ZAI_API_KEY` / `BIGMODEL_API_KEY` / `ZHIPU_API_KEY`; **never read from other tools' config** | Tube · cyan-blue · Z mark | `glm-*`; pi provider `zai-coding*`; Codex zai config |
| **ChatGPT · Codex** | `token_count.rate_limits` snapshot inside the rollout file (5h / weekly), updated on file change, **zero network** | None needed | Bottle · emerald · OpenAI logo | Codex `gpt*` / `o1*` / `o3*` / `codex*`; pi provider `openai` |
| **Kimi Code** | `GET api.kimi.com/coding/v1/usages`, polled like Zhipu; both response shapes are parsed | **Auto-read** from `~/.kimi/config.toml` → `~/.kimi-code/credentials/kimi-code.json` (can be turned off), or entered manually / `KIMI_API_KEY` | Tube · violet | `kimi-*` / `moonshot-*`; pi provider `kimi` / `moonshot` |
| **Claude subscription** (Pro / Max) | `GET api.anthropic.com/api/oauth/usage`, 5h / 7d `utilization` percentage | After **explicit authorization**, reads Claude Code's OAuth credentials (Keychain → `~/.claude/.credentials.json`) on each request — never stored, revocable | Bottle · coral | `claude-*` in Claude Code logs; pi provider `anthropic` / `claude` |

- **Key resolution chain** (per provider): environment variable → file saved in Settings → auto-read (Kimi only, opt-out) → otherwise **simulation mode**. The UI always shows the source.
- The Zhipu monitor endpoint, Kimi `/usages`, and Anthropic `/oauth/usage` are first-party but **undocumented** APIs: limits are identified by `type + unit + number` rather than position; failures back off exponentially and keep the last snapshot.
- Balance-based accounts (DeepSeek, Zhipu pay-as-you-go, OpenAI API) have no 5-hour window and are left for P1; the endpoints are verified, and adding one = one catalog entry + one `QuotaSource`.

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 📖 Usage

### Floating containers

- **Drag** to move; position is remembered per screen; drag acceleration drives the slosh
- **Hover** for the HUD: remaining % · reset countdown · weekly remaining · tokens today
- **Right-click**: change vessel (tube / bottle) · size · Settings… · Rerun onboarding · Remove · Quit
- Below 20% the liquid glows red as a warning; refills automatically at reset; can hide itself during screen recording / sharing

### Keyboard shortcuts

Click a container first to give it key focus (the app is never activated and the foreground is left alone):

| Key | Action | Key | Action |
|---|---|---|---|
| `⌘,` | Open Settings | `⌘G` | Refresh all quotas now |
| `⌘1` / `⌘2` / `⌘3` | Container size S / M / L | `⌘D` | Dev stats (fps / GPU / CPU) |
| `⌘R` | Recompile the shader from disk (edit `.metal` without rebuilding) | `⌘Q` | Quit |

### Settings

**Right-click a container → Settings…** (or `⌘,`). A title-bar-free Liquid Glass panel; every change **applies immediately**:

| Tab | Contents |
|---|---|
| General | Language (System / 简体中文 / English) · auto-read the Kimi CLI key · rerun onboarding · reset (clears preferences and containers, **keeps keys**) |
| Containers | Container list: shape · show / hide · remove; `+ Add` lists providers without a container; size; hover HUD / floating logo / hide while recording; reset window positions. At least one must remain |
| Accounts | One group per provider: quota status / 5h used / countdown / weekly / tokens today · refresh; API key (masked · verify & save · delete); site; poll interval (1–5 min) |

- Preferences live in `~/Library/Preferences/local.tokenbottle.plist`; keys in `~/.config/tokenbottle/…` (files `0600`, directory `0700`).
- Log sources (Claude Code / Codex / pi-agent) are scanned silently in the background and never exposed; without logs, the level follows the quota endpoint only.

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🧱 Architecture

**API anchoring + log-driven motion**: the quota endpoint returns the authoritative level every 2 minutes; between polls, local usage events are converted into level deltas at an estimated capacity and play the drain animation live. When the drift gets too large, a spring pulls the level back — a gentle refill, never a jump.

```mermaid
flowchart LR
    subgraph logs["Local logs · silent background scan"]
        L1["Claude Code<br/>~/.claude/projects"]
        L2["Codex<br/>~/.codex/sessions"]
        L3["pi-agent<br/>~/.pi/agent/sessions"]
    end
    subgraph quota["Quota sources · anchoring"]
        Q1["Zhipu / Kimi / Anthropic<br/>vendor endpoints"]
        Q2["Codex rollout<br/>rate_limits snapshot"]
    end
    L1 & L2 & L3 --> W["LogWatcher<br/>incremental reads · requestId dedup"]
    W -->|UsageEvent · routed by model + provider| H["DataHub<br/>driven by ProviderCatalog"]
    Q1 & Q2 -->|AccountSnapshot| H
    H --> S["LiquidSimulation<br/>springs · slosh · drain / refill"]
    S --> R["Metal shader<br/>LiquidPanel non-activating panel"]
```

```mermaid
sequenceDiagram
    participant L as Local logs
    participant S as Liquid state machine
    participant Q as Vendor quota API
    L->>S: UsageEvent → level −ΔL (drain)
    L->>S: more events stack…
    loop every 2 min / at reset / 30 s after a local event
        Q->>S: authoritative level L* (spring-corrected on drift)
    end
```

- **The catalog is data, not code**: each provider is a `ProviderDef` (color, routing, key requirement, sites, default shape) + one `QuotaSource`. Adding a provider touches neither onboarding, settings, nor the container model.
- **Account × log source are two dimensions**: `glm-*` and `kimi-*` entries in the same Claude Code log flow to different bottles.
- The SwiftUI settings / onboarding windows ride in an `.accessory` app via `NSHostingView`; the Metal layer owns every high-frame-rate animation.

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🛠 Development

```bash
cd app
./build.sh --bench                             # offscreen shader benchmark
B=build/TokenBottle.app/Contents/MacOS/TokenBottle
$B --detect [--verbose]                        # run detection once, print JSON; --verbose adds key source and routing
$B --verify zhipu-coding-plan                  # verify once with the resolved key (writes nothing)
$B --keystore-test                             # key file write / permissions / delete round-trip
$B --snapshot both 0.72 /tmp/snap              # render dark / light PNGs (the screenshots on this page)
```

| Env var | Effect |
|---|---|
| `TB_LOG_STATS=1` | GUI run: print fps / GPU / CPU / quota every second |
| `TB_LOG_EVENTS=1` | Print scan timing, usage-event routing, detection results (no keys) |
| `TB_DEMO=1` | Replay random usage events automatically |
| `TB_DEBUG_KEYS=1` | Single-letter debug keys: `Space` simulate usage · `B` big drain · `R` refill · `[` `]` slosh gain · `C` cycle color … |
| `TB_SHADER_DIR=/path` | Load `Liquid.metal` from this directory |

**Where to tune**: surface / bubbles / glass → `Sources/Shaders/Liquid.metal` (`⌘R` reloads instantly); springs and slosh → `LiquidSimulation` in `Core.swift`; providers / colors / routing → `Providers/ProviderCatalog.swift`.

More in [app/README.md](app/README.md), the [PRD](docs/PRD.md), and the [settings / onboarding spec](docs/SPEC-settings-onboarding.md) (all in Chinese).

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 📊 Performance

Measured on Apple M5 / macOS 27.2 / 60 Hz:

| | |
|---|---|
| Shader cost (offscreen, bubbles / wave amplitude maxed) | Tube **p50 0.087 ms**, bottle **0.099 ms**; two containers ≈ 0.2 ms / frame (budget: ≤ 0.3 ms per container) |
| On-screen frame rate | **30 fps** idle, **50–60 fps** active; 0.03–0.25 ms CPU per frame |
| Detection (`--detect`) | **279 ms**: 20 pi-agent / 6 Codex files in the last 48 h |
| Size | `TokenBottle.app` ≈ 3.4 MB; zip ≈ 2.5 MB |

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🗂 Repository Layout

```
TokenBottle/
  app/
    build.sh                     swiftc + .app packaging (collects Sources recursively, links SwiftUI)
    install.sh                   one-shot install on the target Mac (permissions / quarantine / re-sign)
    Info.plist                   LSUIElement · macOS 26+
    Assets/                      floating logo textures (glm.png / gpt.png)
    Sources/
      AppDelegate.swift          entry point, CLI modes, container orchestration, onboarding / settings, HUD
      Core.swift                 uniforms, shader loading, LiquidSimulation physics
      Renderer.swift             MTKView renderer, LiquidPanel (floating panel + context menu + position memory)
      Offscreen.swift            --snapshot / --bench offscreen rendering
      Data.swift                 LogSource, LogWatcher, DataHub (catalog-driven routing + anchoring)
      Providers/
        QuotaSource.swift        protocol, AccountSnapshot, QuotaError
        ProviderCatalog.swift    provider catalog (four entries), KeyHint, usage routing
        ZhipuCodingPlanQuota.swift · CodexRolloutQuota.swift · KimiCodingQuota.swift · AnthropicOAuthQuota.swift
      Settings/
        SettingsStore.swift      single source of truth for preferences (@Published + change broadcast)
        KeyStore.swift           multi-key 0600 files + resolution chain
        SourceDetector.swift     two-layer detection (log sources / providers)
        OnboardingWindow.swift   three-step onboarding (SwiftUI)
        SettingsWindow.swift     three-tab settings (SwiftUI)
      Shaders/Liquid.metal       container SDF, surface, bubbles, glass, graduation marks, cork
  brand/                         icon, logo, banners
  docs/                          PRD · settings & onboarding spec
  screenshot/                    screenshots on this page (--snapshot offscreen renders)
```

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🧭 Roadmap

- [ ] Refill pour animation and "wine legs" on the glass
- [ ] Menu bar icon (`NSStatusItem`), launch at login
- [ ] Balance-based accounts (DeepSeek, Zhipu pay-as-you-go, OpenAI API monthly budget)
- [ ] Real-key / real-subscription testing for Kimi and Claude (parsing already verified against fixtures)
- [ ] Keychain storage, more log-source adapters (Gemini CLI, OpenCode …)
- [ ] WidgetKit widgets, dashboard with Swift Charts, Claude Code hooks trigger, URL scheme

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>

## 🤝 Contributing

Issues and pull requests are welcome!

- Write commit messages **in English** following [Conventional Commits](https://www.conventionalcommits.org/) — for example `feat(providers): ...` or `fix(renderer): ...`
- Read the decision log in [docs/PRD.md](docs/PRD.md) and the tuning notes in [app/README.md](app/README.md) before making changes
- Adding a provider = one `ProviderDef` in `ProviderCatalog` + one `QuotaSource`; onboarding / settings / the container model stay untouched

<p align="right">(<a href="#readme-top">back to top ⬆️</a>)</p>
