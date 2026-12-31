# T3Pad

[![iPadOS](https://img.shields.io/badge/iPadOS-26%20%2F%2027-0A84FF?logo=apple&logoColor=white)](https://github.com/DyskHITACHI/T3Pad/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E.svg)](LICENSE)
[![CI](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml/badge.svg)](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml)

**Native, local-first AI coding workspace for iPadOS 26 / 27** built in Swift 6 with Apple Liquid Glass, standalone **`iPad Direct`** agent execution, optional **PC Host Bridge** sync, in-browser **`esbuild-wasm`** live TSX/React preview, an offline **`v86`** x86 sandbox, and a native **Remote Desktop** bridge.

Designed for **iPad 11 (A16, 6 GB RAM)** with strict memory guards and zero mandatory cloud backend.

> **Language:** English | [Polski (README.pl.md)](README.pl.md)

---

## Architecture

```mermaid
flowchart LR
    subgraph IPAD["iPad (T3Pad — Swift 6 / iPadOS 26-27)"]
        UI["Liquid Glass UI<br/>(3-mode resizable split)"]
        ORCH["AgentOrchestrator<br/>(Pause / Resume / Stop,<br/>thoughtSignature, 500 KB guard)"]
        KC["Apple Keychain<br/>(OAuth + BYOK + PAT)"]
        FS["Documents/Projects<br/>(Files app & USB-C)"]
        PREV["LocalHTTPServer<br/>+ esbuild-wasm VFS preview"]
        V86["v86 x86 Sandbox<br/>(t3v86:// offline WKURLSchemeHandler)"]
        USE["TokenUsageStore<br/>(PC / iPad Direct / Combined)"]
    end

    subgraph PC["Optional Host PC (LAN / Tailscale)"]
        BR["bridge/t3pad_bridge.py<br/>(6-digit PIN pairing, Bearer auth)"]
        RDP["scripts/pc_remote_desktop_server.py<br/>(HTTP/WS screen & input bridge)"]
    end

    subgraph CLOUD["AI & Git Providers"]
        LLM["Gemini / OpenAI / Anthropic /<br/>OpenRouter / NVIDIA / Mistral"]
        GH["GitHub REST & GraphQL<br/>(github_commit_and_push, Gist sync)"]
    end

    UI --> ORCH
    ORCH <--> KC
    ORCH <--> FS
    ORCH --> PREV
    ORCH <--> LLM
    ORCH <--> GH
    UI --> V86
    USE <--> GH
    UI <-. "LAN / Tailscale (PIN)" .-> BR
    UI <-. "LAN / Tailscale (Token)" .-> RDP
```

## Key Features

- **Apple Liquid Glass Workspace (iPadOS 26 / 27)** — Native `.glassEffect` on iOS 26+ with `.ultraThinMaterial` fallback, specular hairline borders, spring motion, Markdown chat bubbles with one-tap copy, and a **3-mode layout** (`Chat 100%` / `2-panel` / `3-panel`) with draggable bottom resize pills.
- **Standalone `iPad Direct` Execution** — Automatically runs directly from the iPad when the PC bridge is offline. Supports multi-provider BYOK API keys and OAuth sessions stored in Apple `Keychain`, preserves Gemini/Antigravity **`thoughtSignature`** blocks across tool-calling loops, auto-loads `AGENTS.md`, `CLAUDE.md`, and `PROJECT_CONTEXT.md`, and commits/pushes via `github_commit_and_push`.
- **Multi-Provider AI with Live Model Sync & 429/503 Auto-Failover** — Built-in presets for Google Gemini, OpenAI, Anthropic Claude, OpenRouter Free (`HTTP-Referer` & `X-Title: T3Pad`), NVIDIA NIM, Mistral, Group, and custom OpenAI-compatible endpoints. Live model discovery cached to `Application Support/model_catalog_cache.json` with automatic fallback on rate limits (`HTTP 429` / `503`) and structured JSON tool-calling fallback for models without native `tools` support.
- **Live Agent Control & Notifications** — Pinned `LiveAgentStatusBar` with live elapsed timer, step log, **Pause / Resume** without losing context, immediate **Stop** (cancelling active `URLSession` tasks), `BGContinuedProcessingTask` background protection, and `.timeSensitive` completion notifications.
- **Optional Zero-Reauth PC Host Bridge** — Lightweight Python server (`bridge/t3pad_bridge.py`) paired via a 6-digit PIN and constant-time Bearer token comparison (`hmac.compare_digest`). Syncs threads, files, Git diffs, usage metrics, and MCP JSON-RPC calls over LAN or Tailscale.
- **Built-in Live Preview (`esbuild-wasm`)** — Embedded `127.0.0.1:8080` HTTP server + WebKit VFS plugin that compiles TSX/React/CSS in-device with hot reload and strict CSP (`wasm-unsafe-eval`, `blob:` workers).
- **Remote Desktop & Offline x86 Sandbox** — Touch-first PC control via `scripts/pc_remote_desktop_server.py` (tap, long-press, double-tap, drag, scroll, pinch-to-zoom, shortcuts) plus an optional `noVNC` fallback, alongside an offline **`v86` WebAssembly** emulator (`64–512 MB` RAM, FreeDOS/KolibriOS/Windows 95–98 images, `V86Exchange` shared folder).
- **3-Mode Usage Dashboard** — Tracks `PC`, `iPad Direct` (live token counting from API responses), and `Combined + Limits` with daily charts, model/provider breakdowns, and optional private GitHub Gist / iCloud KVS sync.

## Quick Start

### Install on iPadOS 26 / 27 (SideStore / AltStore / LiveContainer)

1. Add the OTA source URL in **SideStore** -> **Sources**:
   ```text
   https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json
   ```
2. Install **T3Pad** — future builds keep bundle ID `com.t3pad.app` for seamless updates without losing local projects or Keychain entries.
3. Alternatively, download **`T3Pad-unsigned.ipa`** from [GitHub Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest).

### Optional: Run the PC Host Bridge

```bash
python bridge/t3pad_bridge.py --host 0.0.0.0 --port 8787
```

On Windows PowerShell:

```powershell
.\bridge\start_bridge.ps1 -Port 8787
```

Enter your PC's LAN or Tailscale URL (for example `http://192.0.2.10:8787` or your Tailscale MagicDNS/IP) and the 6-digit pairing PIN in **T3Pad -> Settings**. For remote access outside your LAN, always use a private tunnel such as **Tailscale** or **WireGuard** — never expose the bridge directly to the public internet.

See [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for full details.

## Verification & Tests

Run the full automated verification suite (13 tests covering tool-calling loops, 500 KB memory guards, checkpoint resume, GitHub tree commits, Swift 6 / iPadOS static audits, SideStore `source.json` generation, PC bridge PIN auth, `thoughtSignature`, `LiveAgentStatusBar`, and 429/503 auto-failover):

```bash
python3 scripts/verify_t3pad.py
```

Run the `esbuild-wasm` VFS live-preview test (requires `esbuild-wasm` installed or `ESBUILD_WASM_PATH` set):

```bash
npm --prefix Tests install --no-save esbuild-wasm
node Tests/esbuild_preview_test.mjs
```

## Security & Privacy

- **Zero hardcoded personal IPs, usernames, or API keys** in source code.
- Credentials, OAuth tokens, and GitHub PATs live strictly in **Apple Keychain** on the device.
- Bridge and Remote Desktop servers use random secrets generated on first run and verified with `hmac.compare_digest`.
- Report vulnerabilities privately following [SECURITY.md](SECURITY.md).

## Contributing & Documentation

- [Setup & Troubleshooting Guide](docs/SETUP_GUIDE.md)
- [Architecture Deep Dive](docs/ARCHITECTURE.md)
- [Polish Documentation (`README.pl.md`)](README.pl.md)
- [Contributing Guidelines](CONTRIBUTING.md)
- [Security Policy](SECURITY.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)
- [Changelog](CHANGELOG.md)

## License

Released under the [MIT License](LICENSE).
