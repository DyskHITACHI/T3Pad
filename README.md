# T3Pad (iPadOS 26 / 27)

Natywny, lokalny workspace AI **T3 Code** zaprojektowany specjalnie dla **iPada 11 (układ A16, 6 GB RAM, iPadOS 27)**, działający samodzielnie bez potrzeby uruchamiania komputera PC.

## Główne możliwości (po polsku)

- **Tryb samodzielny `iPad Direct` (OAuth bez PC + auto-odświeżanie + `thoughtSignature`):**
  - Gdy mostek PC jest wyłączony (`Offline`), czat automatycznie przełącza się w tryb **`iPad Direct`** i wysyła żądania bezpośrednio z iPada przy użyciu zapisanych w Apple `Keychain` tokenów OAuth kont (**`AN`**, **`A2`**, **`A3`** przez natywny endpoint Google Cloud Code `cloudcode-pa.googleapis.com` z `projectId` i pełnym odsyłaniem `thoughtSignature` / `skip_thought_signature_validator` przy wieloturowych narzędziach, **`CO`**, **`C2`** przez subskrypcyjny endpoint `chatgpt.com/backend-api/codex/responses` z `Chatgpt-Account-Id`, oraz **`Claude`**) z automatycznym odświeżaniem wygasłych tokenów przez `refresh_token`.
  - Autonomiczna praca na repozytorium z iPada: `AgentOrchestrator` automatycznie ładuje kronikę i reguły projektu (`AGENTS.md`, `CLAUDE.md`, `PROJECT_CONTEXT.md`) oraz obsługuje bezpośredni commit/push i aktualizację opisu repozytorium narzędziem `github_commit_and_push`.
  - Dymki czatu renderują pełny **Markdown** (`inline code`, pogrubienia `**tekst**`, nagłówki `#`/`##`/`###`, listy i wieloliniowe bloki kodu ```` ``` ```` z przyciskiem kopiowania).
  - Ręczne klucze API w Ustawieniach działają jako opcjonalny zapas; na dolnym pasku wyświetlany jest czytelny status **`iPad Direct`** vs **`PC Host`**.
- **Szybkie tworzenie projektów (`+ Nowy projekt`) i przejrzysty panel boczny:**
  - Przycisk **`+ Nowy projekt`** na górze panelu bocznego tworzy nowe projekty w **`Documents/Projects`** (z szablonami: Pusty, Strona WWW HTML/CSS/JS, Swift, Python, Markdown), importuje z aplikacji Pliki lub podpina GitHub.
  - Sekcje w panelu bocznym ułożone kolejno: **`Przypięte`** -> **`iPad`** -> **`z t3code`** -> **`Pliki i projekty z iPada`** (tworzenie plików/folderów, zmiana nazwy, edycja i podgląd).
- **Elastyczny układ 3 trybów i dolny uchwyt szerokości:**
  - Przycisk układu w prawym górnym pasku przełącza **3 tryby** (`Tylko Czat 100%` -> `2 panele: Kod + Czat` -> `3 panele: Kod + Czat + Kolejka/Diff`), a przytrzymanie otwiera menu wyboru.
  - Dolna pigułka uchwytu na liniach podziału pozwala płynnie zmieniać szerokość paneli palcem (z haptyką w połowie, resetem po podwójnym stuknięciu i automatycznym zwinięciem po przeciągnięciu do krawędzi) oraz wracać 1 stuknięciem przez pigułkę przy krawędzi.
- **Zero-Reauth Mostek PC (`T3Pad Host Bridge` -> `t3code`):**
  - Parowanie jednym 6-cyfrowym kodem PIN przez LAN / Tailscale (`bridge/t3pad_bridge.py`, domyślnie port `8787`) — wszystkie aktywne sesje kont na PC (**`AN`**, **`A2`**, **`A3`**, **`CO`**, **`C2`**, **`Claude`**) działają natychmiast na iPadzie bez ponownego logowania lub 2FA.
  - Przełącznik kont **1 kliknięciem** w pasku kompozytora pozwala zmienić konto (np. `AN` ↔ `A2` ↔ `A3`) w połowie wątku w razie limitu zapytań.
- **Dwukierunkowa synchronizacja wątków i projektów PC:**
  - Synchronizacja w czasie rzeczywistym wątków (`Settle`, przypięcia, status pracy, czas względny, historia wiadomości) oraz lokalnych projektów PC (`example-user` na hoście `Desktop`) z bezpiecznym podglądem plików i szufladą **Git Diff** zoptymalizowaną pod dotyk.
- **Pełny selektor modeli i `Thinking Level` (jak w `t3code`):**
  - Szyna dostawców/kont (`★`, `ALL`, `CO`, `C2`, `Claude`, `AN`, `A2`, `A3`), wyszukiwarka modeli z podglądem skrótów (`⌘1`..`⌘9`), pełny katalog z **`Gemini 4 Hydrogen`**, **`Gemini 4 Neon`**, **`gpt-6-luna`**, Codex i Claude oraz kolumna **`Thinking Level`** (`Low`, `Medium`, `High`, `Extra`) zapisywana dla każdego wątku + powiadomienia lokalne z dźwiękiem po zakończeniu runów `High` / `Extra`.
- **Panel Analityczny `Usage` (Koszty, Tokeny i Limity):**
  - Filtry środowiska, dostawcy, zakresu czasu (`Past 24h`, `7 days`, `30 days`, `90 days`), przełącznik `Cost` / `Tokens` / `Limits`, wykres liniowo-warstwowy zużycia dziennego, pasek `Totals` (w tym oszczędności z cache), pasek podziału tokenów oraz tabela `Breakdown` (`Model` | `Day`).
- **Lokalny system plików i integracja z aplikacją Pliki (`Files`):**
  - `UIFileSharingEnabled` oraz `LSSupportsOpeningDocumentsInPlace` udostępniają katalog `Documents/Workspaces` bezpośrednio w aplikacji **Pliki** oraz po USB-C.
  - Import plików/folderów przez `UIDocumentPickerViewController` oraz zdjęć i wideo przez `PhotosPicker`.
- **Wielodostawcowy Agent AI (BYOK + Auto-Sync + Auto-Failover 429/503):**
  - Jednym stuknięciem skonfigurujesz presety: **Google Gemini (AI Studio / Gemini 4 / Neon)** (`gemini-3.7-flash`, `gemini-3.6-flash`, `gemini-3.5-pro`, `gemini-3.1-pro`, `gemini-2.5-flash` + własny `Model ID`, np. `gemini-neon` / `gemini-4-neon`), **OpenAI (ChatGPT Neon / Codex)** (`neon`, `chatgpt-neon`, `gpt-5-codex`, `o4-mini`), **NVIDIA NIM**, **OpenRouter Free** (z nagłówkami `HTTP-Referer` i `X-Title: T3Pad`), **Groq**, **Mistral**, **Anthropic Claude** oraz **Custom OpenAI-Compatible**.
  - **Automatyczna synchronizacja katalogu modeli (`ModelCatalogService`):** przy uruchomieniu aplikacji, zapisie klucza w Apple Keychain / zmianie Base URL oraz po powrocie na pierwszy plan (gdy cache ma >6 godz.) T3Pad automatycznie pobiera aktualne modele (`GET /v1beta/models?key=...` dla Gemini oraz `GET <baseURL>/models` dla pozostałych) i zapisuje je lokalnie w `Application Support/model_catalog_cache.json` do użycia offline.
  - **Domyślny Auto-Failover (`HTTP 429` / `503`):** w razie limitu zapytań agent automatycznie przełącza się na kolejnego skonfigurowanego dostawcę bez utraty kontekstu i kolejki zadań (`W kolejce` / `W trakcie` / `Gotowy diff` / `Zakończone`).
  - Natywne narzędzia plikowe (`list_files`, `read_file` z limitem 500 KB i porcjowaniem linii, `write_file`, `patch_file`, `delete_file`, `search_text`, `fetch_web_asset`) oraz awaryjny fallback JSON promptowy dla darmowych modeli bez natywnego `tools`.
- **Prawdziwe wykonanie w tle (zablokowany ekran / PiP):**
  - Cała pętla agenta, operacje dyskowe, synchronizacja GitHub i eksport `AVFoundation` działają w natywnym Swifcie, chronione przez `BGContinuedProcessingTask` z paskiem postępu Live Activity, sesję tła `URLSessionConfiguration.background` oraz atomowe checkpointy w `Application Support/T3Pad/checkpoints/`.
- **Podgląd Live (`WKWebView` + `esbuild-wasm`) i Cloud Browser:**
  - Wbudowany serwer HTTP (`Network.framework` na `localhost:8080`) z `esbuild-wasm` do natychmiastowej kompilacji TSX/React/CSS w przeglądarce iPada z hot-reloadem.
  - Przypięte zakładki subskrypcji WWW: **`https://gemini.google.com`**, **`https://chatgpt.com`** oraz **GitHub Codespaces / Actions**.
- **GitHub REST/GraphQL Sync i Studio Mediów MP4 (`AVFoundation`):**
  - Pobieranie drzewa repozytorium, lokalne diffy i wieloplikowe commity + push bez lokalnego `git`.
  - Scenorysy AI ze zdjęć/klipów i sprzętowe renderowanie `.mp4` z zapisem do `Plików` oraz Biblioteki Zdjęć.

## Instalacja na iPadOS 26/27 (SideStore / AltStore OTA)

1. Pobierz najnowszy plik **`T3Pad-unsigned.ipa`** ze strony [GitHub Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest) lub dodaj źródło OTA **`source.json`** bezpośrednio w SideStore / AltStore:
   `https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json`
2. Otwórz **SideStore** (lub **LiveContainer**) na iPadzie -> w zakładce **Sources** dodaj powyższy link `source.json` (albo zaimportuj pobrany plik `.ipa`).
3. Zainstaluj **T3Pad** jednym kliknięciem — kolejne wydania zachowają stały `com.t3pad.app` i automatycznie zaktualizują aplikację przez OTA bez utraty projektów w `Plikach` ani kluczy w Keychain.

## Testy weryfikacyjne na Windows / Linux

```bash
python scripts/verify_t3pad.py
node Tests/esbuild_preview_test.mjs
```
