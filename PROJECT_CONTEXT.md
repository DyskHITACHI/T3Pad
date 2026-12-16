# T3Pad - Project Context

- **Wersja:** v1.0.17 (build 17)
- **Gałąź:** `main` (repozytorium: `DyskHITACHI/T3Pad`)
- **Środowisko:** T3Pad na iPadzie 11 (A16, 6 GB RAM, iPadOS 26/27, Swift 6 Strict Concurrency, `iPad Direct` + opcjonalny mostek `PC Host`).
- **Główne moduły (aktualna mapa):**
  - `T3Pad/Views/LiquidGlassStyle.swift`: komponenty Apple Liquid Glass (`.glassEffect` + `.ultraThinMaterial` fallback + krawędzie spekularne).
  - `T3Pad/Views/LiveAgentStatusBar.swift` + `AgentOrchestrator.swift` + `CompletionNotificationService.swift`: przypięty pasek postępu pracy agenta (zegar `TimelineView` co 1s, lista kroków z czasami, `Pauza / Wznów`, `Zakończ` z anulowaniem `URLSession`, powiadomienia `.timeSensitive` i `beginBackgroundTask`).
  - `T3Pad/Views/RemoteDesktopView.swift` + `RemoteDesktopClient.swift` + `scripts/pc_remote_desktop_server.py`: zakładka **Pulpit PC** (`desktopcomputer`) z natywnym strumieniem WebSocket/HTTP, obsługą dotyku (`tap`, `longPress`, `doubleTap`, drag, scroll, pinch-to-zoom), klawiaturą, skrótami (`Win`, `Ctrl+C`, `Ctrl+V`, `Alt+Tab`) oraz trybem `noVNC Web`.
  - `T3Pad/Views/WindowsSandboxView.swift`: zakładka **Windows** (`macwindow`) uruchamiana lokalnie na iPadzie offline w oparciu o `v86` WebAssembly + `WKURLSchemeHandler` (`t3v86://`, `Application Support/v86`, RAM 64–512 MB, presety FreeDOS / KolibriOS / Windows 95/98 `.img`/`.iso`, katalog wymiany `V86Exchange`, klawisze `Ctrl+Alt+Del` / `Win` / `F1–F12` + opcja `Windows VM (noVNC)`).
  - `T3Pad/Views/UsageView.swift` + `TokenUsageStore.swift` + `GitHubClient.swift`: rozbudowany dashboard **Usage** z 3 środowiskami (`PC (t3code)`, `Tylko iPad (iPad Direct)`, `Łącznie + Limity`), synchronizacją w tle przez prywatny GitHub Gist (`t3pad-usage-sync.json`) i iCloud KVS oraz raportowaniem zużycia tokenów bezpośrednio z `LLMClient.swift`.
- **Zasady operacyjne:**
  1. Zawsze odczytuj cały plik przed modyfikacją (`read_file` od początku do końca).
  2. Zachowuj pełną zgodność z Swift 6 Strict Concurrency, obsługę `thoughtSignature`, OAuth `iPad Direct`, `ModelCatalogService`, Auto-Failover 429/503 oraz limit 500 KB `MemoryGuard`.
  3. Po każdej zmianie zaktualizuj `PROJECT_CONTEXT.md`, `CHANGELOG.md`, `README.md`, `AGENTS.md`, `CLAUDE.md` i `source.json`, wypchnij na `origin/main` (`github_commit_and_push` z aktualizacją opisu repozytorium `About`) i Release notes.
  4. Z PC zawsze monitoruj `.github/workflows/build-ipa.yml` aż do `completed / success` i pobierz świeży `T3Pad-unsigned.ipa` na Pulpit Windows.
- **Ostatnie zadanie:** Wdrożono `LiveAgentStatusBar` (Pauza/Wznów/Zakończ + powiadomienia `.timeSensitive`), zakładkę `Pulpit PC` + skrypt hosta `pc_remote_desktop_server.py`, lokalny emulator `Windows` (`v86` offline) oraz 3-trybowe `Usage` z chmurową synchronizacją Gist/iCloud.
- **Stan na koniec dnia (2026-12-17):** Wszystkie zmiany z v1.0.17 przeszły lokalne testy (`13/13` oraz `esbuild-wasm`) i są bezpiecznie zapisane lokalnie na gałęzi `main` (commit `f2c13ae`). Na jutro pozostał `git push origin main` (po podaniu PAT GitHub), monitoring CI `.github/workflows/build-ipa.yml` oraz pobranie/wgranie świeżego `.ipa` na iPada.
