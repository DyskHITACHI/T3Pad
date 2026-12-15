# T3Pad — Standing Repository Rules for Coding Agents

These rules apply automatically to every future session and task in this repository (T3 Code, Claude Code, Codex, and automated agents):

1. **Weryfikacja kodu przed commitem (Obowiązkowa):**
   - Zawsze przed commitem sprawdź spójność typów, pełną zgodność z **Swift 6 Strict Concurrency** (`@MainActor`, `Sendable`, `actor`, brak przestarzałych API iPadOS 27), bezpieczną obsługę błędów sieciowych (`HTTP 429/503` Auto-Failover) i `KeychainStore`, oraz uruchom pełny zestaw testów bez regresji (`python scripts/verify_t3pad.py` i `node Tests/esbuild_preview_test.mjs`).
   - Zachowuj włączone domyślnie: `ModelCatalogService` (auto-sync Gemini `/v1beta/models`, OpenAI/NIM/OpenRouter/Groq/Mistral `/models`), zapis offline w `Application Support/model_catalog_cache.json`, limit 500 KB `MemoryGuard`, `BGContinuedProcessingTask` oraz checkpointy.

2. **Automatyczna aktualizacja GitHuba przy każdej zmianie:**
   - Zaktualizuj plik `README.md` (polska lista funkcji i instrukcja), dopisz wpis z datą do `CHANGELOG.md`, zaktualizuj opis repozytorium na GitHubie (**About / description** przez API/CLI, gdy zmienia się zestaw głównych możliwości) oraz dopilnuj, aby opis najnowszego wydania (**Release notes** w GitHub Releases i `versionDescription` w `source.json`) jasno opisywał każdą nowo dodaną funkcję i poprawkę.

3. **Kontrola wdrożenia CI i pobranie artefaktu na Pulpit:**
   - Wypchnij zmiany (`feat:` / `fix:`) na `origin main`, monitoruj workflow `.github/workflows/build-ipa.yml` w GitHub Actions aż do uzyskania statusu **`completed / success`**.
   - Zweryfikuj obecność oraz rozmiar nowego **`T3Pad-unsigned.ipa`** w najnowszym Release i aktualność **`source.json`** (w tym `buildVersion` i `downloadURL`), a na końcu pobierz świeży **`T3Pad-unsigned.ipa`** bezpośrednio na Pulpit Windows (`$env:USERPROFILE\Desktop\T3Pad-unsigned.ipa`), gotowy do szybkiego wgrania przez Sideloadly.
