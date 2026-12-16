# T3Pad — Pełna Kronika Projektu i Pamięć Architektoniczna (`PROJECT_CONTEXT.md`)

> **Cel dokumentu:** Ten plik jest stałą pamięcią repozytorium `DyskHITACHI/T3Pad`. Jest automatycznie ładowany przez `AgentOrchestrator.swift` do promptu systemowego każdego wątku uruchamianego bezpośrednio na iPadzie (`iPad Direct`), aby każdy kolejny agent znał pełną historię prac, architekturę plików oraz obowiązkowe zasady pracy.

---

## 1. Obowiązkowe reguły pracy samodzielnej z iPada (Nadrzędne)

Każdy agent pracujący w tym repozytorium (zarówno z poziomu iPada w `T3Pad`, jak i z poziomu PC w `T3 Code` / `Claude Code` / `Codex`) **MUSI** stosować poniższe 3 zasady bez czekania na przypomnienie użytkownika:

1. **Zawsze odczytuj cały plik przed modyfikacją:**
   - Przed jakąkolwiek edycją lub przepisaniem pliku agent **MUSI** odczytać pełną zawartość modyfikowanego pliku (`read_file` od pierwszej do ostatniej linii w kolejnych porcjach, bez skracania ani zgadywania fragmentów), aby nie usunąć ani nie nadpisać istniejących funkcji, zabezpieczeń Swift 6 ani kontraktów UI.
2. **Automatyczna aktualizacja kroniki projektu po każdej zmianie:**
   - Po każdym wdrożeniu nowej funkcji, poprawce lub refaktoryzacji agent **MUSI** dopisać czytelny opis zmian (co dokładnie zmieniono i dlaczego) do:
     * `PROJECT_CONTEXT.md`
     * `CHANGELOG.md`
     * `README.md`
     * `AGENTS.md` i `CLAUDE.md` (jeśli zmieniono reguły pracy lub domyślne zachowanie).
3. **Automatyczny commit, push i aktualizacja opisów na GitHubie po każdej zmianie:**
   - Po każdej modyfikacji kodu na iPadzie agent **MUSI** automatycznie wykonać commit i push na gałąź `origin/main` repozytorium `DyskHITACHI/T3Pad` (na iPadzie narzędziem `github_commit_and_push` korzystającym z PAT w Apple Keychain) oraz zaktualizować opis repozytorium (`About / description`) i opis wydania (`Release notes`) o nowe funkcje.
   - Z poziomu PC po wypchnięciu należy dodatkowo uruchomić testy (`python scripts/verify_t3pad.py` + `node Tests/esbuild_preview_test.mjs`), monitorować `.github/workflows/build-ipa.yml` aż do statusu `completed / success`, zweryfikować `T3Pad-unsigned.ipa` + `source.json` oraz pobrać świeży `T3Pad-unsigned.ipa` na Pulpit Windows.

---

## 2. Kronika wydań i historii zmian (`v1.0.1` – `v1.0.12`)

- **`v1.0.1` – `v1.0.5` (`8000ae3` – `3eec089`):**
  - Zbudowano fundament aplikacji **T3Pad** dla iPadOS 26/27 (cel sprzętowy: iPad 11 A16, 6 GB RAM, `deploymentTarget: "26.0"`, `SWIFT_STRICT_CONCURRENCY: complete`, brak `FoundationModels`).
  - Dodano natywny edytor plików w `Documents` (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), serwer HTTP `LocalHTTPServer` (`localhost:8080`) + podgląd `WKWebView` z `esbuild-wasm`, wideo MP4 przez `AVFoundation`, pobieranie w tle (`BGContinuedProcessingTask` + `BackgroundTransferSession`), checkpointy na dysku (`AgentCheckpointStore`), synchronizację GitHub REST/GraphQL (`GitHubClient`), presety wielodostawcowe + `ModelCatalogService` + `HTTP 429/503 Auto-Failover`, przypięte zakładki WWW (`gemini.google.com`, `chatgpt.com`) oraz automatyczny OTA `source.json` dla SideStore/AltStore.
  - Rozwiązano błędy Swift 6 (`ToolSchemaDefinition: Sendable`, `GitBlobDescriptor: Sendable`) i przełączono budowanie CI na niezawodny przepływ Xcode 26/27.
- **`v1.0.6` – `v1.0.9` (`64d1e8a` – `a664646`):**
  - Wdrożono **Mostek PC Zero-Reauth** (`bridge/t3pad_bridge.py` + `T3HostBridgeClient` + `T3BridgeSyncService`) pozwalający parować iPada 6-cyfrowym PIN-em po LAN/Tailscale (`http://192.168.0.131:8787`) z kontami `AN`, `A2`, `A3`, `CO`, `C2`, `Claude`.
  - Przebudowano selektor modeli (`T3ModelPickerPopover`) z szyną kont, wyszukiwarką `⌘1..⌘9`, modelami `Gemini 4 Hydrogen`, `Gemini 4 Neon`, `gpt-6-luna`, `Claude 5.5` i kolumną `Thinking Level` (`Low`, `Medium`, `High`, `Extra`).
  - Dodano ekran analityczny `Usage` (`UsageDashboardView`), szufladę `GitDiffDrawerView`, ciemny motyw `#16141F` / `#1E1B29` (`T3Theme`) oraz lokalne powiadomienia `LocalNotificationService` dla runów `High`/`Extra`.
  - Przełączono runner GitHub Actions na `macos-15-intel` (`a59991c`), unikając kolejek `arm64`, oraz zastąpiono wywołania `acp-mcp-call.cmd` cichym klientem HTTP JSON-RPC (`_call_mcp_http` -> `127.0.0.1:3773/mcp`) i `CREATE_NO_WINDOW` w zadaniu `T3PadHostBridge` (`7febea0`), eliminując miganie okien `cmd.exe`.
- **`v1.0.10` (`2ad4d25`, `c22a8c6`):**
  - Wdrożono tryb samodzielny **`iPad Direct`** (`OAuthSessionService` z zapisem sesji OAuth w Apple `Keychain` i odświeżaniem przez `refresh_token`, automatyczne przełączanie przy offline PC, wskaźnik `iPad Direct` vs `PC Host`).
  - Dodano przycisk **`+ Nowy projekt`** (`NewProjectSheet.swift` -> `Documents/Projects` + szablony: Pusty, Strona WWW HTML/CSS/JS, Swift, Python, Markdown + import z Plików + GitHub).
  - Uporządkowano sekcje panelu bocznego w kolejności: `+ Nowy projekt` -> `Przypięte` -> `iPad` -> `z t3code` -> `Pliki i projekty z iPada`.
  - Wdrożono elastyczny układ **3 trybów** (`Tylko Czat 100%` -> `2 panele` -> `3 panele`, przełączanie stuknięciem i menu po przytrzymaniu) z dolnymi uchwytami-pigułkami do płynnego przeciągania szerokości, haptyką w punkcie 50/50, podwójnym stuknięciem resetującym oraz pigułkami przywracania paneli.
- **`v1.0.11` (`c6cc7dd`, `0eed87a`):**
  - Przekierowano tokeny OAuth Codexa (`CO`, `C2`) z płatnego `api.openai.com` na subskrypcyjny **`https://chatgpt.com/backend-api/codex/responses`** (`stream: true`, `store: false`, `Chatgpt-Account-Id`, `OpenAI-Beta: responses=experimental`, `Originator: Codex Desktop`) z odczytem modeli z `/backend-api/codex/models?client_version=1.0.0`.
  - Przekierowano OAuth Antigravity (`AN`, `A2`, `A3`) na **`https://cloudcode-pa.googleapis.com/v1internal:generateContent`** (+ `:loadCodeAssist` dla `cloudaicompanionProject`) z pełnym pakietem (`clientId`, `clientSecret`, `projectId`) z `t3pad_bridge.py`.
  - Dodano `MarkdownBubbleView.swift` do renderowania `inline code`, pogrubień, nagłówków, list i bloków kodu z przyciskiem kopiowania.
- **`v1.0.12` (bieżące wydanie):**
  - Naprawiono wieloturową pętlę narzędzi Antigravity / Gemini: `LLMClient.swift` i `AgentOrchestrator.swift` przechowują oryginalne `thoughtSignature` (`thoughtSignature` / `thought_signature` oraz bloki `thought: true`) i dołączają `thoughtSignature` (z fallbackiem `skip_thought_signature_validator`) bezpośrednio do każdego `part` z `functionCall` przed wysłaniem `functionResponse`.
  - Dodano narzędzie **`github_commit_and_push`** w `LLMClient.swift`, `AgentOrchestrator.swift` i `GitHubClient.updateRepositoryAbout` do samodzielnego commitowania, wypychania i aktualizacji opisu repozytorium z iPada.
  - Wymuszono automatyczne ładowanie `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` do promptu systemowego każdej rozmowy w `iPad Direct`.

---

## 3. Mapa plików i odpowiedzialności modułów

### Rdzeń aplikacji i modele (`T3Pad/App/`, `T3Pad/Models/`)
- `T3Pad/App/T3PadApp.swift` — punkt wejścia `@main`, inicjalizacja `WorkspaceManager`, `ModelCatalogService`, `AgentOrchestrator`, `T3BridgeSyncService`, `LocalHTTPServer`, `MediaComposerService`, `BackgroundDownloadManager`, odświeżanie po powrocie na pierwszy plan (`scenePhase == .active`).
- `T3Pad/App/AppDelegate.swift` — obsługa zdarzeń sesji tła `URLSession` i `BGTaskScheduler`.
- `T3Pad/Models/WorkspaceModels.swift` — stałe `MemoryGuard` (500 KB), definicje 8 dostawców AI (`AIProvider`), zakładki (`WorkspaceTab`), projekty (`WorkspaceProject`), węzły plików, zadania agenta, diffy i rekordy mediów.
- `T3Pad/Models/T3BridgeModels.swift` — paleta `T3Theme` (`#16141F`, `#1E1B29`), `ThinkingLevel` (`Low`/`Medium`/`High`/`Extra`), konta `T3AccountSession`, `OAuthTokenCredential` (z `projectId`), `ProjectTemplate`, `WorkspaceLayoutMode`, modele analityki `UsageAnalyticsData`.

### Warstwa AI, OAuth i checkpointów (`T3Pad/Services/AI/`)
- `T3Pad/Services/AI/LLMClient.swift` — aktor komunikacji AI:
  * Google Gemini AI Studio (klucz API) oraz Antigravity Cloud Code OAuth (`https://cloudcode-pa.googleapis.com/v1internal:generateContent` + `daily-cloudcode-pa`), z pełną obsługą `thought` + `thoughtSignature` (`skip_thought_signature_validator`) w wieloturowym tool-callingu.
  * ChatGPT/Codex OAuth (`https://chatgpt.com/backend-api/codex/responses`, SSE `stream: true`, `Chatgpt-Account-Id`, `/backend-api/codex/models`) oraz zapasowe OpenAI-compatible (`/chat/completions` z fallbackiem JSON dla modeli bez `tools`).
  * Anthropic (`x-api-key` lub OAuth `Bearer` + `anthropic-beta: oauth-2025-04-20`).
  * Definicje narzędzi lokalnych i GitHub (`list_files`, `read_file`, `write_file`, `patch_file`, `delete_file`, `search_text`, `fetch_web_asset`, `github_commit_and_push`).
- `T3Pad/Services/AI/AgentOrchestrator.swift` — pętla zadań (kolejka T3, do 12 kroków), automatyczne wstrzykiwanie `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` do `systemPrompt`, wybór uwierzytelnienia (1. OAuth z `OAuthSessionService` z auto-odświeżaniem po `401/403`, 2. rotacja kont OAuth `AN`/`A2`/`A3`/`CO`/`C2`, 3. opcjonalne klucze BYOK), checkpointy i powiadomienia `High`/`Extra`.
- `T3Pad/Services/AI/OAuthSessionService.swift` — magazyn `OAuthTokenCredential` w Apple `Keychain`, odświeżanie `access_token` przez `refresh_token`, ekstrakcja `chatgpt_account_id` z JWT i wykrywanie `cloudaicompanionProject` przez `:loadCodeAssist`.
- `T3Pad/Services/AI/ModelCatalogService.swift` — automatyczne pobieranie list modeli live + zapis offline w `Application Support/model_catalog_cache.json` + domyślny `Auto-Failover`.
- `T3Pad/Services/AI/AgentCheckpointStore.swift` — atomowy zapis kolejki i tur rozmowy w `Application Support/T3Pad/checkpoints/`.

### System plików, GitHub, mostek PC, tło i media (`T3Pad/Services/...`)
- `T3Pad/Services/Filesystem/WorkspaceManager.swift` — obsługa projektów w `Documents/Projects` i `Documents/Workspaces`, szablony startowe (`ProjectTemplate`), tworzenie plików/folderów, zmiana nazw, przypinanie, odczyt porcjowany (500 KB `MemoryGuard`), `UnifiedDiffGenerator.swift`.
- `T3Pad/Services/GitHub/GitHubClient.swift` — pobieranie drzewa repozytorium, commit+push (`git/blobs`, `git/trees`, `git/commits`, `git/refs`), `updateRepositoryAbout`, GraphQL oraz GitHub Actions logs.
- `T3Pad/Services/Bridge/T3HostBridgeClient.swift` & `T3BridgeSyncService.swift` — komunikacja z mostkiem PC (`http://<IP>:8787`), parowanie 6-cyfrowym PIN-em, zapis tokenów OAuth do `OAuthSessionService`, synchronizacja wątków/plików PC i `Usage`.
- `T3Pad/Services/Background/` (`BackgroundExecutionCoordinator.swift`, `BackgroundTransferSession.swift`, `BackgroundDownloadManager.swift`) — wykonanie w tle z `BGContinuedProcessingTask` i `URLSessionConfiguration.background`.
- `T3Pad/Services/Preview/LocalHTTPServer.swift`, `Media/MediaComposerService.swift`, `Notifications/LocalNotificationService.swift`, `Security/KeychainStore.swift`.

### Interfejs użytkownika (`T3Pad/Views/`)
- `RootSplitView.swift` — 3 tryby układu (`Tylko Czat 100%`, `2 panele`, `3 panele`), dolny uchwyt pigułkowy inspektora, pigułki powrotu przy krawędziach, modal `+ Nowy projekt`.
- `WorkspaceSidebarView.swift` — przycisk `+ Nowy projekt` u góry i kolejność sekcji: `Przypięte`, `iPad`, `z t3code`, `Pliki i projekty z iPada`.
- `NewProjectSheet.swift` — modal tworzenia projektów w `Documents/Projects` (5 szablonów), importu z Plików i GitHuba.
- `CodeAndAgentView.swift` — edytor kodu + główny widok czatu z dolnym uchwytem szerokości, przełącznikiem kont (`AN`/`A2`/`A3`/`CO`/`C2`/`Claude`) i wskaźnikiem `iPad Direct` vs `PC Host`.
- `MarkdownBubbleView.swift` — renderowanie Markdown w dymkach czatu (`inline code`, nagłówki, pogrubienia, listy, bloki kodu z przyciskiem Kopiuj).
- `T3ModelPickerPopover.swift`, `UsageDashboardView.swift`, `GitDiffDrawerView.swift`, `SettingsSheet.swift`, `CloudRunnerView.swift`, `LivePreviewView.swift`, `MediaStudioView.swift`, `TaskQueueInspectorView.swift`, `BackgroundDownloadsView.swift`, `DiffReviewView.swift`, `GitHubSyncSheet.swift`, `DocumentPickers.swift`.

### Automatyzacja PC, CI/CD i testy
- `bridge/t3pad_bridge.py` & `bridge/start_bridge.ps1` — mostek HTTP na porcie `8787` (zadanie `T3PadHostBridge` w Windows), cichy transport HTTP MCP (`127.0.0.1:3773/mcp`), dostarczanie pakietu OAuth (`clientId`, `clientSecret`, `projectId`, `accountId`, `refreshToken`) oraz analityki `Usage`.
- `.github/workflows/build-ipa.yml` — budowanie unsigned `.ipa` pod Xcode 26/27 (`macos-15-intel`, Swift 6), publikacja GitHub Release, generowanie `Release notes` oraz aktualizacja `source.json` dla SideStore.
- `scripts/verify_t3pad.py`, `Tests/simulation_suite.py`, `Tests/esbuild_preview_test.mjs` — testy regresyjne w Pythonie i Node.
