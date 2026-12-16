# T3Pad — Claude Code, iPad Agent & Standing Instructions

Follow `AGENTS.md` and `PROJECT_CONTEXT.md` on every task in this repository (`DyskHITACHI/T3Pad`) without needing extra reminders:

1. **Zawsze odczytaj cały plik przed edycją:** Zanim zmodyfikujesz dowolny plik na iPadzie lub PC, przeczytaj go w całości (`read_file`), aby zachować istniejące funkcje i Swift 6 Strict Concurrency.
2. **Weryfikacja i zachowanie domyślnych mechanizmów:** Zachowuj `iPad Direct` OAuth (`OAuthSessionService`, `thoughtSignature` + `skip_thought_signature_validator` w `LLMClient`, `chatgpt.com/backend-api/codex/responses`), `ModelCatalogService` (auto-sync + cache offline) i `Auto-Failover`; na PC przed commitem uruchom `python scripts/verify_t3pad.py` + `node Tests/esbuild_preview_test.mjs`.
3. **Automatyczna aktualizacja kroniki i GitHuba po każdej zmianie:** Zaktualizuj `PROJECT_CONTEXT.md`, `CHANGELOG.md`, `README.md`, `AGENTS.md` i `CLAUDE.md`, wykonaj commit i push na `origin/main` (na iPadzie narzędziem `github_commit_and_push`) oraz zaktualizuj opis repozytorium (`About`) i `Release notes`.
4. **Kontrola wdrożenia CI i Desktop `.ipa` (PC):** Monitoruj `.github/workflows/build-ipa.yml` do `completed / success`, zweryfikuj `T3Pad-unsigned.ipa` + `source.json` i pobierz świeży `T3Pad-unsigned.ipa` na Pulpit Windows (`$env:USERPROFILE\Desktop\T3Pad-unsigned.ipa`).
