# T3Pad (iPadOS 26 / 27)

Natywny, lokalny workspace AI **T3 Code** zaprojektowany specjalnie dla **iPada 11 (układ A16, 6 GB RAM, iPadOS 27)**, działający samodzielnie bez potrzeby uruchamiania komputera PC.

## Główne możliwości (po polsku)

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
