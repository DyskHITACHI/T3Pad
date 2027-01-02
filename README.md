# T3Pad

**English** · [Polski](README.pl.md)

[![iPadOS](https://img.shields.io/badge/iPadOS-26%20%2F%2027-0A84FF?logo=apple&logoColor=white)](https://github.com/DyskHITACHI/T3Pad/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E.svg)](LICENSE)
[![CI](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml/badge.svg)](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/DyskHITACHI/T3Pad/badge)](https://scorecard.dev/viewer/?uri=github.com/DyskHITACHI/T3Pad)

Write code on an iPad, preview TSX changes and review the result before you push. Start in iPad Direct mode or pair a desktop to work with its files.

---

**I’m actively developing this project.** [Send me a question, bug report or idea](https://github.com/DyskHITACHI/T3Pad/issues/new/choose) in English or Polish. Include the version, steps and expected result. Remove keys, addresses and personal details. [Report vulnerabilities privately](https://github.com/DyskHITACHI/T3Pad/security/advisories/new).

[Try the starter counter](https://dyskhitachi.github.io/T3Pad/) · [Get the IPA](https://github.com/DyskHITACHI/T3Pad/releases/latest) · [Roadmap](ROADMAP.md) · [Ask a question](https://github.com/DyskHITACHI/T3Pad/discussions)

[![Browser demo of the starter counter with App.tsx export](docs/demo.jpg)](https://dyskhitachi.github.io/T3Pad/)

**Try it in your browser.** Choose a step of 1 or 5, edit the heading and download the result as a React component. The shared link includes your title and count. Keep private details out of it.

[Report your first iPad run](https://github.com/DyskHITACHI/T3Pad/issues/new?template=first-run.yml) · [Suggest a starter](https://github.com/DyskHITACHI/T3Pad/issues/4)

## What can I do with an iPad alone?

Imagine a teammate asks you to change a React component while your laptop is at home. In T3Pad you can edit the TSX, run the preview, check the change and push it to a branch. Pair a computer only when you need files or tools on that machine. AI requests go to the provider you configure and may incur charges.

**First run.** With an empty project list, T3Pad creates **Starter React + Tailwind**. Open **src/App.tsx**, change the heading and open Live Preview. Tap **+ Dodaj krok**. The count should move from 2 to 3. The web demo above adapts this interaction. The editor and agent run in the native app.

| What to try | Where to inspect it |
| --- | --- |
| Follow an edit from local files to an in-app preview | [Workspace](T3Pad/Services/Filesystem/WorkspaceManager.swift) · [Preview harness](T3Pad/Resources/preview-harness.html) |
| Pause an agent task and inspect its saved state | [Orchestrator](T3Pad/Services/AI/AgentOrchestrator.swift) · [Checkpoints](T3Pad/Services/AI/AgentCheckpointStore.swift) |
| Review several changed files before a GitHub commit | [Sync sheet](T3Pad/Views/GitHubSyncSheet.swift) · [GitHub client](T3Pad/Services/GitHub/GitHubClient.swift) |
| Check what the automated tests cover | [Simulation suite](Tests/simulation_suite.py) · [Preview test](Tests/esbuild_preview_test.mjs) · [CI runs](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml) |

**Where this could go.** A teacher could distribute a starter project for a class of iPads. A maintainer could test a small UI fix away from a desk. Better recovery after iPadOS suspends a task and more reproducible preview examples would make both workflows easier to trust.

| Problem | First thing to try |
| --- | --- |
| The IPA will not open | The release is unsigned. Follow the [installation guide](docs/SETUP_GUIDE.md) and check signing in your sideloading app. |
| Blank preview | Test the starter first. Check the entry file and imports. Remote dependencies need a connection. |
| Bridge connection fails | Check the PC address, port and pairing PIN on a trusted network. On the iPad, localhost refers to the tablet. |
| Provider returns 429 or 503 | Check quota and availability. Wait before retrying and verify which provider will receive your code. |
| A run stops in the background | Reopen the app, inspect the checkpoint and check the last change before repeating any write. |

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
