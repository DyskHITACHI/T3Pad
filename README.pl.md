# T3Pad (iPadOS 26 / 27)

Natywny, lokalny workspace AI **T3Pad** zaprojektowany dla **iPad 11 (układ A16, 6 GB RAM, iPadOS 26/27)** w **Swift 6 Strict Concurrency**. Działa samodzielnie na iPadzie bez potrzeby uruchamiania PC, a opcjonalnie łączy się z mostkiem **PC Host Bridge** po LAN lub Tailscale.

> **Język:** [English (README.md)](README.md) | Polski

## Główne możliwości

- **Interfejs Apple Liquid Glass (iPadOS 26 / 27)** — natywne `.glassEffect` z fallbackiem do `.ultraThinMaterial`, krawędzie spekularne, dymki Markdown z przyciskiem Kopiuj oraz **3-trybowy układ** (`Tylko Czat 100%` / `2 panele` / `3 panele`) z dolnymi uchwytami zmiany szerokości.
- **Tryb samodzielny `iPad Direct`** — automatyczne działanie bez PC z użyciem kluczy API / tokenów OAuth zapisanych wyłącznie w **Apple Keychain**, pełną obsługą **`thoughtSignature`** w pętli narzędziowej Gemini/Antigravity, automatycznym ładowaniem `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` oraz narzędziem `github_commit_and_push`.
- **Wielodostawcowe AI + Auto-Failover 429/503** — presety dla Google Gemini, OpenAI, Anthropic Claude, OpenRouter Free (`HTTP-Referer`, `X-Title: T3Pad`), NVIDIA NIM, Mistral i endpointów OpenAI-compatible; live cache katalogu modeli (`Application Support/model_catalog_cache.json`) oraz fallback JSON dla modeli bez natywnego `tools`.
- **Pasek statusu na żywo (`LiveAgentStatusBar`)** — zegar odliczający sekundy, historia kroków, **Pauza / Wznów**, natychmiastowe **Zakończ**, ochrona `BGContinuedProcessingTask` i powiadomienia `.timeSensitive`.
- **Opcjonalny mostek PC (`bridge/t3pad_bridge.py`)** — parowanie 6-cyfrowym kodem PIN + stałoczasowa weryfikacja Bearer (`hmac.compare_digest`), synchronizacja wątków, plików, `Git Diff`, statystyk Usage i transport HTTP JSON-RPC.
- **Podgląd Live (`esbuild-wasm`)** — wbudowany serwer `127.0.0.1:8080` + wtyczka VFS kompilująca TSX/React/CSS w urządzeniu z hot-reloadem i CSP (`wasm-unsafe-eval`, `blob:`).
- **Pulpit PC i lokalny emulator `v86` offline** — sterowanie dotykowe przez `scripts/pc_remote_desktop_server.py` (z opcjonalnym `noVNC`) oraz offline'owy emulator x86 `v86` WebAssembly (`64–512 MB` RAM, FreeDOS / KolibriOS / Windows 95–98, katalog `V86Exchange`).
- **Dashboard Usage (3 środowiska)** — `PC`, `iPad Direct` i `Łącznie + Limity` z opcjonalną synchronizacją przez prywatny GitHub Gist lub iCloud KVS.

## Instalacja (SideStore / AltStore / LiveContainer)

1. Dodaj źródło OTA w **SideStore -> Sources**:
   `https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json`
2. Zainstaluj **T3Pad** (bundle ID `com.t3pad.app`) lub pobierz **`T3Pad-unsigned.ipa`** z [GitHub Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest).
3. Jeśli chcesz używać mostka PC, uruchom `python bridge/t3pad_bridge.py --host 0.0.0.0 --port 8787` (lub `.\bridge\start_bridge.ps1`) i wpisz w ustawieniach T3Pad adres swojego hosta LAN/Tailscale (np. `http://192.0.2.10:8787`) oraz 6-cyfrowy PIN. **Nie wystawiaj mostka bezpośrednio do publicznego internetu** — używaj Tailscale/WireGuard.

## Testy

```bash
python3 scripts/verify_t3pad.py
npm --prefix Tests install --no-save esbuild-wasm
node Tests/esbuild_preview_test.mjs
```

Pełna dokumentacja techniczna: [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [SECURITY.md](SECURITY.md), [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencja

[MIT License](LICENSE).
