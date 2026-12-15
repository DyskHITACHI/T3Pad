# T3Pad — Claude Code & Agent Standing Instructions

Follow `AGENTS.md` on every task in this repository without needing extra reminders:

1. **Preserve Automatic Model Syncing & Defaults:**
   - Always keep `ModelCatalogService` automatic model syncing (launch, Keychain save / Base URL edit, and >6h foreground refresh), `Application Support/model_catalog_cache.json` offline persistence, and default `HTTP 429` / `503` auto-failover intact.
   - Maintain strict Swift 6 concurrency (`@MainActor`, `Sendable`, `actor`), iPadOS 26+ baseline + iPadOS 27 compatibility, and `BGContinuedProcessingTask` + checkpoint persistence.

2. **Update Documentation Automatically:**
   - Update `README.md` and prepend a dated Polish entry to `CHANGELOG.md` for every feature, UI tweak, or fix.

3. **Sync to GitHub & Verify CI Automatically:**
   - Run `python scripts/verify_t3pad.py` (and `node Tests/esbuild_preview_test.mjs`), commit (`feat: ...` / `fix: ...`), push to `origin main`, and monitor `.github/workflows/build-ipa.yml` until the updated `T3Pad-unsigned.ipa` and `source.json` succeed.
