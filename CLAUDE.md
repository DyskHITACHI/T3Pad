# T3Pad — Claude Code & Agent Standing Instructions

Follow `AGENTS.md` on every task in this repository without needing extra reminders:

1. **Weryfikacja kodu przed commitem:** Sprawdź spójność typów, Swift 6 Strict Concurrency (`@MainActor`, `Sendable`, `actor`), obsługę błędów sieciowych / `KeychainStore` (w tym `ModelCatalogService` auto-sync, cache offline i `HTTP 429/503` Auto-Failover) oraz uruchom `python scripts/verify_t3pad.py` + `node Tests/esbuild_preview_test.mjs`.
2. **Automatyczna aktualizacja GitHuba:** Zaktualizuj `README.md`, `CHANGELOG.md`, opis repozytorium (GitHub About / description) oraz Release notes najnowszego wydania (wraz z `source.json`), jasno opisując każdą nową funkcję i poprawkę.
3. **Kontrola wdrożenia CI i Desktop `.ipa`:** Wypchnij zmiany na `origin main`, monitoruj `.github/workflows/build-ipa.yml` do `completed / success`, zweryfikuj `T3Pad-unsigned.ipa` i `source.json`, a następnie pobierz świeży `T3Pad-unsigned.ipa` na Pulpit Windows (`$env:USERPROFILE\Desktop\T3Pad-unsigned.ipa`).
