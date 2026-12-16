# Historia zmian (CHANGELOG)

## [2026-12-16] v2.3 (v1.0.12) Obsługa `thoughtSignature`, narzędzie `github_commit_and_push` i pełna kronika `PROJECT_CONTEXT.md`
- Naprawiono błąd `HTTP 400: Function call is missing a thought_signature` w wieloturowej pętli narzędzi Antigravity/Gemini: `LLMClient.swift` zapisuje `thoughtSignature` (`thoughtSignature` / `thought_signature`) oraz bloki `thought: true` i odsyła `thoughtSignature` (z fallbackiem `skip_thought_signature_validator`) bezpośrednio przy każdym `functionCall` przed `functionResponse`.
- Dodano kronikę projektu `PROJECT_CONTEXT.md` z kompletną mapą modułów oraz zaktualizowano `AGENTS.md` i `CLAUDE.md` o obowiązkowe zasady pracy z iPada (czytanie całego pliku przed edycją, automatyczna aktualizacja kroniki oraz automatyczny commit/push i aktualizacja opisów GitHuba).
- Dodano automatyczne ładowanie `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` do promptu systemowego w `AgentOrchestrator.swift` oraz narzędzie `github_commit_and_push` (+ `GitHubClient.updateRepositoryAbout`) do samodzielnego wypychania zmian z iPada.

## [2026-12-16] v2.2 Natywne endpointy OAuth (Codex ChatGPT + Antigravity Cloud Code) i Markdown w czacie
- Naprawiono autoryzację **`CO` / `C2` (Codex)** w trybie `iPad Direct`: zamiast płatnego `api.openai.com` klient używa endpointu subskrypcji ChatGPT `https://chatgpt.com/backend-api/codex/responses` (`stream: true`, `Chatgpt-Account-Id`, `OpenAI-Beta: responses=experimental`, `Originator: Codex Desktop`) z pobieraniem dostępnych modeli z `/backend-api/codex/models`.
- Naprawiono autoryzację i odświeżanie **`AN` / `A2` / `A3` (Antigravity)**: `t3pad_bridge.py` przekazuje kompletny pakiet sesji (`access_token`, `refresh_token`, `client_id`, `client_secret`, `project_id`, `account_id`), a `LLMClient` + `OAuthSessionService` używają natywnego `cloudcode-pa.googleapis.com/v1internal:generateContent` (oraz najpierw odświeżają `access_token` po `HTTP 401`, zanim przełączą konto).
- Dodano widok `MarkdownBubbleView.swift` w dymkach czatu: formatowanie `inline code` monospace, pogrubień `**tekst**`, nagłówków (`#`, `##`, `###`), list oraz bloków kodu (```` ``` ````) z przyciskiem **Kopiuj**.

## [2026-12-15] v2.1 Tryb iPad Direct (OAuth), przycisk + Nowy projekt i układ 3 trybów z uchwytem szerokości
- Naprawiono brak odpowiedzi AI przy wyłączonym PC: dodano `OAuthSessionService` z zapisem zsynchronizowanych sesji OAuth (`AN`, `A2`, `A3`, `CO`, `C2`, `Claude`) w Apple `Keychain`, automatycznym odświeżaniem `access_token` przez `refresh_token`, obsługą Bearer OAuth w `LLMClient.swift` oraz automatycznym przełączaniem na **`iPad Direct`** (ze statusem `iPad Direct` vs `PC Host` obok wyboru konta i obsługą lokalnych narzędzi plikowych).
- Dodano przycisk **`+ Nowy projekt`** nad panelem bocznym (`NewProjectSheet.swift`) z szablonami startowymi (`Pusty`, `HTML/CSS/JS`, `Swift`, `Python`, `Markdown`) w katalogu `Documents/Projects`, importem z Plików oraz klonowaniem GitHuba.
- Uporządkowano sekcje panelu bocznego w kolejności: **`+ Nowy projekt`** -> **`Przypięte`** -> **`iPad`** -> **`z t3code`** -> **`Pliki i projekty z iPada`** (z dodawaniem folderów, zmianą nazw i przypinaniem).
- Dodano **3-trybowy przełącznik układu** (`100% Czat` -> `2 panele` -> `3 panele` + menu po przytrzymaniu), dolne uchwyty-pigułki na liniach podziału do płynnej zmiany szerokości palcem (z haptyką, podwójnym stuknięciem resetującym i zwijaniem do krawędzi), przyciski zwijania w nagłówkach oraz pigułki szybkiego powrotu przy krawędziach.

## [2026-12-15] Ciche wywołania HTTP MCP w mostku PC (`t3pad_bridge.py`)
- Zastąpiono wywołania `acp-mcp-call.cmd` bezpośrednim klientem Streamable HTTP JSON-RPC (`_call_mcp_http` -> `127.0.0.1:3773/mcp`) oraz dodano flagę `CREATE_NO_WINDOW` dla procesów `git` i trybu awaryjnego na Windows, całkowicie eliminując miganie okien `cmd.exe` na PC podczas wysyłania poleceń z iPada.
- Dodano alias `/health` oraz obsługę `pythonw.exe` (`sys.stdout is not None`) dla stałego zadania w tle na Windows.

## [2026-12-15] Przełączenie runnera CI na macos-15-intel (Xcode 26.3)
- Przełączono `.github/workflows/build-ipa.yml` z `macos-15` na `macos-15-intel` (który ma preinstalowane Xcode 26.x do kompilacji krzyżowej `-sdk iphoneos` `arm64`), aby ominąć 15-minutowe kolejki na runnerach `macOS arm64`.

## [2026-12-15] Poprawka enum AIProvider w T3ModelPickerPopover (Swift 6)
- Poprawiono literówkę `.openAI` -> `.openai` w `T3ModelPickerPopover.swift` przy wyborze modeli Codex oraz dodano regułę wykrywania w `Tests/simulation_suite.py`.

## [2026-12-15] v2.0 Zero-Reauth Mostek PC, Pełny Selektor Modeli, Dashboard Usage i Ciemny Motyw
- Dodano serwer mostka **`bridge/t3pad_bridge.py`** (+ `bridge/start_bridge.ps1`) oraz klienta Swift (`T3HostBridgeClient`, `T3BridgeSyncService`) do bezpiecznego parowania 6-cyfrowym kodem PIN po LAN/Tailscale — aktywne sesje kont na PC (`AN`, `A2`, `A3`, `CO`, `C2`, `Claude`) działają od razu w T3Pad bez ponownego logowania ani 2FA.
- Dodano **1-kliknięciowy przełącznik kont** (`AN` / `A2` / `A3` / `CO` / `C2` / `Claude`) w pasku kompozytora do natychmiastowej zmiany konta w trakcie wątku po przekroczeniu limitów.
- Przebudowano **selektor modeli (`T3ModelPickerPopover`)** na wzór `t3code`: lewa szyna kont z ulubionymi (`★`), wyszukiwarka ze skrótami (`⌘1`..`⌘9`), pełna lista modeli (`Gemini 4 Hydrogen`, `Gemini 4 Neon`, `gpt-6-luna`, Codex, Claude) oraz prawa kolumna **`Thinking Level`** (`Low`, `Medium`, `High`, `Extra`).
- Dodano zakładkę analityczną **`Usage`** (`UsageDashboardView`): filtry zakresu czasu (`Past 24h`, `7 days`, `30 days`, `90 days`), tryby `Cost` / `Tokens` / `Limits`, wykres dziennego zużycia, metryki `Totals`, pasek podziału tokenów i tabelę `Breakdown` (`Model` | `Day`).
- Dodano dwukierunkową synchronizację wątków PC (`Settle`, przypięcia, status pracy) i plików projektów PC, wysuwaną szufladę **`Git Diff`** (`GitDiffDrawerView`), ciemny motyw `#16141F` / `#1E1B29` (`T3Theme`) oraz lokalne powiadomienia iPadOS z dźwiękiem po zakończeniu runów `High` / `Extra`.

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
