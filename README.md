# T3Pad (iPadOS 26 / 27)

Natywny, lokalny workspace AI **T3 Code** zaprojektowany specjalnie dla **iPad 11 (układ A16, 6 GB RAM, iPadOS 27)**, działający samodzielnie bez potrzeby uruchamiania komputera PC.

## Główne możliwości (Apple Liquid Glass & iPad Direct)

- **Interfejs Apple Liquid Glass (iPadOS 27):**
  - Natywne API Liquid Glass (`#available(iOS 26.0, *)` z `.glassEffect` i wielowarstwowym fallbackiem do `.ultraThinMaterial`, krawędziami spekularnymi 0.5–1px, miękkimi cieniami głębi i płynnymi animacjami `.spring`).
  - Pływające kapsuły wpisywania, szklane pigułki wyboru kont (`AN`, `A2`, `A3`, `CO`, `C2`, `Claude`), szklany selektor modeli i myślenia, przezroczyste dymki czatu z Markdown oraz szklany przycisk `+ Nowy projekt`.
- **Tryb samodzielny `iPad Direct` (OAuth bez PC + `thoughtSignature`):**
  - Gdy mostek PC jest wyłączony (`Offline`), czat automatycznie przełącza się w tryb **`iPad Direct`** i wysyła żądania bezpośrednio z iPada przy użyciu zapisanych w Apple `Keychain` tokenów OAuth kont (`AN`, `A2`, `A3` przez `cloudcode-pa.googleapis.com` z pełnym wsparciem `thoughtSignature` / `thought_signature`; `CO`, `C2` przez `chatgpt.com/backend-api/codex/responses`; `Claude` z odświeżaniem `refresh_token`).
  - Autonomiczna praca na repozytorium z poziomu iPada: `AgentOrchestrator` automatycznie ładowany z `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` oraz bezpośredni commit/push narzędziem `github_commit_and_push`.
  - Płynne renderowanie Markdown w dymkach czatu (`MarkdownBubbleView`: `inline code`, pogrubienia, nagłówki, listy i bloki kodu ze szklanym przyciskiem Kopiuj).
- **Szybkie tworzenie projektów (`+ Nowy projekt`) i uporządkowany panel boczny:**
  - Przycisk `+ Nowy projekt` nad panelem bocznym otwiera `NewProjectSheet` z szablonami startowymi (`Pusty`, `HTML/CSS/JS`, `Swift`, `Python`, `Markdown`) w katalogu `Documents/Projects`, importem z Plików oraz klonowaniem GitHub.
  - Kolejność sekcji panelu bocznego: **`+ Nowy projekt`** -> **`Przypięte`** -> **`iPad`** -> **`z t3code`** -> **`Pliki i projekty z iPada`**.
- **Elastyczny układ 3 trybów i dolny uchwyt szerokości:**
  - Przełącznik w prawym górnym rogu obsługuje **3 tryby** (`Tylko Czat 100%` -> `2 panele` -> `3 panele` + menu po przytrzymaniu).
  - Dolne pigułki uchwytu na liniach podziału umożliwiają płynną zmianę szerokości paneli palcem (z hęptykiem, resetem dwukrotnym stuknięciem i zwijaniem do krawędzi).
- **Zero-Reauth Mostek PC (`T3Pad Host Bridge` -> `t3code`):**
  - Parowanie 6-cyfrowym kodem PIN po LAN / Tailscale – aktywne sesje kont na PC (`AN`, `A2`, `A3`, `CO`, `C2`, `Claude`) działają od razu w T3Pad bez ponownego logowania ani 2FA.
  - 1-kliknięciowy przełącznik kont w pasku kompozytora oraz dwukierunkowa synchronizacja plików i wątków z wysuwaną szufladą `Git Diff`.
- **Pełny selektor modeli i Thinking Level:**
  - Szyna kont (`⭐`, `ALL`, `CO`, `C2`, `Claude`, `AN`, `A2`, `A3`), wyszukiwarka modeli ze skrótami, pełny katalog (`Gemini 4 Hydrogen`, `Gemini 4 Neon`, `gpt-6-luna`, Codex, Claude) oraz kolumna `Thinking Level` (`Low`, `Medium`, `High`, `Extra`).
- **Dashboard Usage i ciemny motyw (3 środowiska + Cloud Sync):**
  - Rozbudowana zakładka `Usage` w stylu desktopowego `t3code` z 3 środowiskami: **`PC (t3code)`**, **`Tylko iPad (iPad Direct)`** (lokalne zużycie zliczane na żywo z API) oraz **`Łącznie + Limity`** (suma PC + iPad i podgląd limitów kont `AN`, `A2`, `A3`, `CO`, `C2`, `Claude`).
  - Automatyczna synchronizacja poza domem (gdy PC jest wyłączony) przez prywatny GitHub Gist (`t3pad-usage-sync.json`) i iCloud KVS, z filtrami (`Past 24h`, `7 days`, `30 days`, `90 days`), wykresem dziennym, kartami `Totals` i tabelą `Breakdown`.
- **Pasek statusu agenta na żywo (`LiveAgentStatusBar`), Pauza / Wznów i Zakończ:**
  - Przypięty nad pigułkami kont szklany pasek z zegarem odliczającym sekundy na żywo, listą wykonanych kroków z czasami, wstrzymywaniem pętli bez utraty kontekstu, natychmiastowym zatrzymaniem żądań HTTP/tasków oraz powiadomieniami `.timeSensitive` po zakończeniu.
- **Pulpit PC (`desktopcomputer`) i lokalny Windows Sandbox (`macwindow`):**
  - **`Pulpit PC`**: natywny mostek ekranu i sterowania dotykowego (`WebSocket` / `HTTP Snapshot` przez `scripts/pc_remote_desktop_server.py`) z pinch-to-zoom, kliknięciami/przewijaniem/drag&drop, klawiaturą, skrótami Windows oraz zapasowym trybem `noVNC Web`.
  - **`Windows`**: lokalny emulator x86 offline na iPadzie w oparciu o `v86` WebAssembly (`Application Support/v86`), z doborem RAM `64–512 MB`, presetami (`KolibriOS`, `FreeDOS`, `Windows 95 / 98`), importem własnych `.img`/`.iso`, folderem wymiany `V86Exchange`, klawiszami systemowymi (`Ctrl+Alt+Del`, `Win`, `F1–F12`) oraz podglądem `Windows VM (noVNC)`.
- **Lokalny system plików i integracja z aplikacją Pliki (`Files`):**
  - Katalog `Documents/Workspaces` bezpośrednio w aplikacji Pliki i przez USB-C. Import plików i wideo przez `PhotosPicker`.
- **Wielodostawcze AI (Auto-Sync & Auto-Failover):**
  - Presets: Google Gemini, OpenAI, NVIDIA NIM, OpenRouter Free (z `HTTP-Referer` i `X-Title: T3Pad`), Group, Mistral, Anthropic Claude oraz Custom OpenAI-Compatible.
  - Automatyczna synchronizacja katalogu modeli live (`ModelCatalogService`) z cache w `Application Support/model_catalog_cache.json` oraz domyślny Auto-Failover (`HTTP 429` / `503`).
- **Prawdziwe wykonanie w tle i podgląd Live (`esbuild-wasm`):**
  - Operacje tła chronione przez `BGContinuedProcessingTask` i sesję `URLSession`. Wbudowany serwer HTTP (`localhost:8080`) z `esbuild-wasm` do natywnej kompilacji TSX/React/CSS z hot-reloadem w przeglądarce iPadOS.

## Instalacja na iPadOS 26 / 27 (SideStore / AltStore OTA)

1. Pobierz najnowszy plik **`T3Pad-unsigned.ipa`** ze strony [GitHub Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest) lub dodaj źródło OTA:
   `https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json`
2. Otwórz **SideStore** (lub **LiveContainer**) na iPadzie -> w zakładce **Sources** dodaj powyższy link źródłowy.
3. Zainstaluj **T3Pad** jednym kliknięciem – kolejne wydania zachowują bundle ID `com.t3pad.app` i automatycznie aktualizują aplikację bez utraty projektów w `Plikach` ani kluczy w Keychain.

## Testy weryfikacyjne na Windows / Linux
```bash
python scripts/verify_t3pad.py
node Tests/esbuild_preview_test.mjs
```
