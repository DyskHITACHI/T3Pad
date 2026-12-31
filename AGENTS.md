# T3Pad ‒ Standing Repository Rules for Coding Agents

These rules apply automatically to every future session and task in this repository (`DyskHITACHI/T3Pad`) ‒ both on PC (`T3 Code`, `Claude Code`, `Codex`) and directly inside **T3Pad (`iPad Direct`)**:

1. ***Zawsze pobieraj cały plik przed modyfikacją (Obowiązkowe na iPadzie i PC):***
   - Przed jakimkolwiek edycji lub zastąpieniem pliku agent **MUSI** odczytać pełną zawartość modyfikowanego pliku (`read_file` od początku do końca, bez skracania ani zgadywania fragmentów), aby nie nadpisać istniejących funkcji ani zabezpieczyć Swift 6.
   - Zobacz pełną kronikę pracy i mapę modułów w `PROJECT_CONTEXT.md` (plik ten jest też automatycznie wstrzykiwany do promptu systemowego w `AgentOrchestrator.swift`).

2. ***Weryfikacja kodu i zachowanie domyślnych mechanizmów przed commitem:***
   - Sprawdź spójność typów, pełną zgodność z **Swift 6 Strict Concurrency** (`@MainActor`, `Sendable`, `actor`, brak przestarzłych API iPadOS 27), obsługę `thoughtSignature` (`skip_thought_signature_validator`) dla narzędzi Antigravity/Gemini, obsługę OAuth `iPad Direct` (`OAuthSessionService` + `chatgpt.com/backend-api/codex/responses` + `cloudcode-pa.googleapis.com`), `KeychainStore` oraz uruchom testy (`python scripts/verify_t3pad.py` i `node Tests/esbuild_preview_test.mjs`).
   - Zachowaj wdrożone domyślnie: `ModelCatalogService` (auto-sync + `model_catalog_cache.json`), HTTP 429/503 Auto-Failover, limit 500 KB `MemoryGuard`, `BGContinuedProcessingTask`, checkpointy, `LiveAgentStatusBar` + `CompletionNotificationService` (`.timeSensitive`), `RemoteDesktopView` (`Pulpit PC`), `WindowsSandboxView` (`Windows` v86 offline) oraz 3-trybowe `UsageView` + `TokenUsageStore` (Gist + iCloud).

3. ***Automatyczna aktualizacja kroniki projektu i GitHub po każdej zmianie:***
   - Po każdej nowej funkcji, poprawce lub refaktoryzacją agent **MUSI** dopisać czytelny opis zmian w `PROJECT_CONTEXT.md`, `CHANGELOG.md`, `README.md` (polska lista funkcji), `AGENTS.md` i `CLAUDE.md`.
   - Następnie bez czekania na przypomnienie użytkownika agent **MUSI** wykonać commit i push na `origin/main` (na iPadzie przez narzędzie `github_commit_and_push` z kluczem PAT z Keychain) oraz zaktualizować opis repozytorium (`About / description`) i `Release notes`.

4. ***Kontrola wdrożenia CI i pobranie artefaktu na Pulpit (PC):***
   - Po wypchnięciu z PC monitoruj `.github/workflows/build-ipa.yml` aż do uzyskania statusu **`completed / success`**, zweryfikuj `T3Pad-unsigned.ipa` + `source.json` i pobierz świeży `T3Pad-unsigned.ipa` na Pulpit Windows (`$env:USERPROFILE\Desktop\T3Pad-unsigned.ipa`).

Use documentation addresses in examples. Keep withdrawn builds out of the OTA feed.

Keep the EN/PL browser example aligned with the starter in WorkspaceManager.swift.
