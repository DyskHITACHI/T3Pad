# T3Pad — Standing Repository Rules for Coding Agents

These rules apply automatically to every future session and task in this repository (T3 Code, Claude Code, Codex, and automated agents):

1. **Preserve Automatic Model Syncing & Defaults:**
   - Keep automatic live model discovery (`ModelCatalogService`) enabled by default for Google Gemini (`GET /v1beta/models?key=...` filtering `generateContent` and stripping `models/`), OpenAI / NVIDIA NIM / OpenRouter Free / Groq / Mistral / Custom OpenAI-compatible endpoints (`GET <baseURL>/models`), and Anthropic.
   - Keep offline caching in `Application Support/model_catalog_cache.json` (`ModelCatalogService`) and `HTTP 429` / `503` Auto-Failover enabled by default (`true`) in `AgentOrchestrator` whenever adding new LLM providers or models.
   - Preserve Swift 6 strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`), iPadOS 26/27 compliance (no `FoundationModels`, no `UIRequiresFullScreen`, no `UIDesignRequiresCompatibility`, 500 KB `MemoryGuard`), and `BGContinuedProcessingTask` + atomic checkpoint persistence.

2. **Update Documentation Automatically:**
   - On every feature addition, UI adjustment, or bugfix, update the Polish feature list in `README.md` and prepend a dated entry in Polish to `CHANGELOG.md`.

3. **Sync to GitHub & Verify CI Automatically:**
   - After local changes, run the verification suite (`python scripts/verify_t3pad.py` and `node Tests/esbuild_preview_test.mjs`).
   - Stage all changes, commit with a descriptive Conventional Commit message (`feat: ...` or `fix: ...`), push to `origin main`, and monitor `.github/workflows/build-ipa.yml` until `T3Pad-unsigned.ipa` and `source.json` are successfully published.
