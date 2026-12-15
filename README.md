# T3Pad (iPadOS 26 / 27)

Lokalne środowisko AI **T3 Code** zaprojektowane natywnie dla iPada 11 (układ A16, 6 GB RAM, iPadOS 27), działające samodzielnie bez włączonego komputera PC.

## Najważniejsze funkcje
- **Lokalny system plików i aplikacja Pliki (`Files`):** `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` wystawiają folder `Workspaces` bezpośrednio w aplikacji `Pliki` oraz przez USB-C.
- **Lokalny Agent AI (BYOK + Kolejka T3):** obsługa Gemini, OpenAI i Anthropic (klucze w Apple Keychain), natywne narzędzia (`list_files`, `read_file`, `write_file`, `patch_file`, `delete_file`, `search_text`, `fetch_web_asset`), ochrona RAM 500 KB i kolejka (`W kolejce` / `W trakcie` / `Gotowy diff` / `Zakończone`).
- **Prawdziwe wykonanie w tle (`BGContinuedProcessingTask` + `URLSession` tła + Checkpointy):** zadania agenta i eksporty `AVFoundation` kontynuują pracę nawet po zablokowaniu ekranu lub podczas oglądania filmu w PiP, z atomowym zapisem postępu w `Application Support/T3Pad/checkpoints/`.
- **Synchronizacja GitHub bez lokalnego `git`:** czysty klient Swift REST + GraphQL (pull drzewa, lokalny unified diff, wieloplikowy commit + push).
- **Podgląd Live (`WKWebView` + `Network.framework` + `esbuild-wasm`):** lokalny serwer HTTP na `localhost:8080`, kompilacja TSX/React/CSS w przeglądarce z hot-reload oraz zakładka **Cloud Browser** (GitHub Codespaces + GitHub Actions).
- **Studio Mediów (`PhotosPicker` + `AVFoundation`):** scenorysy AI i sprzętowy montaż wideo `.mp4` z zapisem do `Plików` i Biblioteki Zdjęć.

## Testy symulacyjne na Windows
```powershell
python Tests/simulation_suite.py
node Tests/esbuild_preview_test.mjs
```
