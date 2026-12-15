# Historia zmian (CHANGELOG)

## [2026-12-15] Poprawka Sendable w GitHubClient (Swift 6)
- Zamieniono tablicę `[String: Any]` w `GitHubClient.pullRepositoryTree` na bezpieczną strukturę `GitBlobDescriptor: Sendable`, eliminując błąd wyścigu danych `sending 'chunk' risks causing data races` pod Xcode 26.3.

## [2026-12-15] Poprawka Swift 6 Strict Concurrency (Xcode 26.3)
- Przekonwertowano `LLMClient.toolDefinitions` na w pełni bezpieczny wątkowo typ `Sendable` (`ToolSchemaDefinition` + `ToolPropertySchema`), usunięto przestarzałe `shouldUseExtendedBackgroundIdleMode` w `BackgroundTransferSession.swift` oraz doprecyzowano zasoby `esbuild` w `project.yml`.

## [2026-12-15] Poprawka runnera CI (Xcode 26/27 na macos-15)
- Przełączono workflow `.github/workflows/build-ipa.yml` na runner `macos-15` z automatycznym wyborem najnowszego `/Applications/Xcode_26*.app` / `Xcode_27*.app`, omijając zator kolejki arm64 na `macos-latest`.

## [2026-12-15] Rozszerzenie wielodostawcowe AI, Auto-Sync modeli i OTA SideStore
- Dodano presety 1-kliknięciem z edytowalnym Base URL i własnym `Model ID`: **Google Gemini (Gemini 4 / Neon)**, **OpenAI (ChatGPT Neon / Codex)**, **NVIDIA NIM**, **OpenRouter Free** (z nagłówkami `HTTP-Referer` i `X-Title: T3Pad`), **Groq**, **Mistral**, **Anthropic Claude** oraz **Custom OpenAI-Compatible**.
- Dodano usługę `ModelCatalogService` z automatyczną synchronizacją live modeli (`/v1beta/models` dla Gemini i `/models` dla endpointów OpenAI-compatible) przy starcie aplikacji, zapisie klucza w Keychain, zmianie Base URL i powrocie na pierwszy plan (>6 godz.), z zapisem offline w `Application Support/model_catalog_cache.json`.
- Włączono domyślnie **Auto-Failover (`HTTP 429` / `503`)** w `AgentOrchestrator` oraz awaryjny retry przez ustrukturyzowany JSON narzędzi w promptcie systemowym dla darmowych modeli bez natywnego `tools`.
- Przypięto szybkie zakładki subskrypcji WWW **`https://gemini.google.com`** oraz **`https://chatgpt.com`** obok GitHub Codespaces w `CloudRunnerView`.
- Zautomatyzowano aktualizację pliku OTA `source.json` (z polami `versionDescription`, `buildVersion` i rozmiarem `.ipa`) oraz generowanie notatek wydania w GitHub Releases na podstawie ostatnich commitów.
- Dodano trwałą pamięć zasad repozytorium w `AGENTS.md` i `CLAUDE.md` oraz zunifikowany skrypt testowy `scripts/verify_t3pad.py`.

## [2026-12-14] Pierwsze wydanie bazowe T3Pad (iPadOS 26 / 27)
- Zbudowano architekturę T3Pad pod iPada 11 (A16, 6 GB RAM, Swift 6 Strict Concurrency): integrację z aplikacją `Pliki`, lokalnego agenta z 7 narzędziami i limitem 500 KB, prawdziwe wykonanie w tle (`BGContinuedProcessingTask`, sesję tła `URLSession`, atomowe checkpointy), klienta GitHub REST/GraphQL, serwer podglądu `esbuild-wasm` oraz studio `AVFoundation` MP4.
