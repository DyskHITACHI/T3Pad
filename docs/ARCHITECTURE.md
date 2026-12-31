# T3Pad Architecture

## Design Principles

1. **Local-first & self-contained** — An iPad alone should be able to edit code, run multi-step AI tool loops, preview React/TSX apps, and push commits to GitHub.
2. **Memory discipline for 6 GB devices** — `AgentOrchestrator` enforces a 500 KB per-read/context safety guard (`MemoryGuard`) and checkpoints state to disk (`AgentCheckpointStore`).
3. **Swift 6 Strict Concurrency** — Isolated actors for filesystem I/O, structured `Task` cancellation on user `Stop`, and `@MainActor` UI state.
4. **Zero silent data exfiltration** — All secrets stay in Keychain; local preview binds strictly to `127.0.0.1`; bridge servers authenticate every request with `hmac.compare_digest`.

## Module Map

| Layer | Files | Responsibility |
| :--- | :--- | :--- |
| **App Lifecycle** | `T3Pad/App/T3PadApp.swift`, `AppDelegate.swift` | Background task registration (`BGContinuedProcessingTask`), URL/lifecycle hooks |
| **Models** | `WorkspaceModels.swift`, `T3BridgeModels.swift` | Provider presets, model definitions, workspace items, bridge DTOs |
| **AI & Agents** | `LLMClient.swift`, `AgentOrchestrator.swift`, `AgentCheckpointStore.swift`, `ModelCatalogService.swift`, `OAuthSessionService.swift` | Tool-calling loops, `thoughtSignature` preservation, 429/503 auto-failover, live catalog caching, repo context autoload (`AGENTS.md`, `CLAUDE.md`, `PROJECT_CONTEXT.md`) |
| **Security** | `KeychainStore.swift` | Encrypted Apple Keychain storage for API keys, OAuth tokens, PATs, and bridge tokens |
| **Filesystem & Git** | `WorkspaceManager.swift`, `UnifiedDiffGenerator.swift`, `GitHubClient.swift` | Sandboxed `Documents/Projects` I/O, unified diffs, GitHub REST/GraphQL tree pulls and multi-file commits |
| **Live Preview** | `LocalHTTPServer.swift`, `Resources/preview-harness.html`, `LivePreviewView.swift` | Loopback HTTP server (`127.0.0.1`) + WebKit `esbuild-wasm` VFS TSX/CSS bundler |
| **PC Bridge & RDP** | `T3BridgeSyncService.swift`, `T3HostBridgeClient.swift`, `RemoteDesktopClient.swift`, `bridge/t3pad_bridge.py`, `scripts/pc_remote_desktop_server.py` | PIN-paired sync bridge, MCP HTTP JSON-RPC forwarding, touch-to-desktop input bridge |
| **Offline Sandbox** | `WindowsSandboxView.swift` | `v86` WebAssembly emulator served via custom `t3v86://` `WKURLSchemeHandler` |
| **Usage & Notifications** | `TokenUsageStore.swift`, `UsageView.swift`, `UsageDashboardView.swift`, `CompletionNotificationService.swift` | 3-environment analytics (`PC`, `iPad Direct`, `Combined`), Gist/iCloud sync, `.timeSensitive` completion alerts |
| **UI & Styling** | `LiquidGlassStyle.swift`, `RootSplitView.swift`, `CodeAndAgentView.swift`, `LiveAgentStatusBar.swift`, `MarkdownBubbleView.swift`, `T3ModelPickerPopover.swift` | Apple Liquid Glass styling, 3-mode split view, live timer/pause/stop bar, Markdown rendering |

## Agent Execution Sequence

```mermaid
sequenceDiagram
    participant U as User
    participant O as AgentOrchestrator
    participant C as AgentCheckpointStore
    participant L as LLMClient
    participant T as Workspace / GitHub Tools

    U->>O: Prompt
    O->>O: Autoload AGENTS.md / CLAUDE.md / PROJECT_CONTEXT.md
    loop Multi-step tool loop (Pause / Cancel aware)
        O->>L: Request (messages + thoughtSignature + tools)
        alt HTTP 429 / 503
            L->>L: Auto-failover to next configured provider
        end
        L-->>O: Assistant text and/or tool calls
        O->>T: Execute tool (read/write/diff/fetch/github_commit_and_push)
        T-->>O: Result (guarded by 500 KB MemoryGuard)
        O->>C: Save checkpoint
    end
    O-->>U: Final Markdown response + completion notification
```

## Live Preview Pipeline

```mermaid
flowchart LR
    WS["Documents/Projects/<app>"] --> MAN["In-memory file manifest"]
    MAN --> SRV["LocalHTTPServer (127.0.0.1:8080)"]
    SRV --> WK["WKWebView (CSP: wasm-unsafe-eval, blob:)"]
    WK --> ES["esbuild-wasm + VFS plugin"]
    ES --> ESM["Bare imports -> esm.sh"]
    ES --> OUT["Bundled ESM + injected CSS"]
```

## Verification Strategy

- `Tests/simulation_suite.py`: End-to-end simulation of tool loops, memory caps, checkpoint recovery, GitHub tree API payloads, Info.plist/workflow validation, Swift 6 static checks, SideStore `source.json` updates, and PIN-paired bridge APIs.
- `scripts/verify_t3pad.py`: Live mock HTTP tests for provider model discovery, offline caching, 429 auto-failover, prompt-JSON tool fallback, presets, and documentation sanity.
- `Tests/esbuild_preview_test.mjs`: Extracts the exact VFS plugin code from `preview-harness.html` and compiles a real TypeScript/React/CSS app through `esbuild-wasm`.
