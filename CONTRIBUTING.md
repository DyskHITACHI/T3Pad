# Contributing to T3Pad

Thanks for taking an interest in T3Pad! Bug reports, documentation improvements, Swift 6 concurrency fixes, and new provider presets are welcome.

## Development Workflow

1. Fork the repository and create a feature branch (`feat/short-name` or `fix/short-name`).
2. Read the whole file before editing it, and keep changes minimal and focused.
3. Follow **Swift 6 Strict Concurrency** (`Sendable`, `@MainActor` isolation, structured cancellation).
4. Never commit real IPs, hostnames, emails, tokens, OAuth files, or unsigned `.ipa` binaries.
5. Run verification before opening a pull request:
   ```bash
   python3 scripts/verify_t3pad.py
   ```
   If you changed `T3Pad/Resources/preview-harness.html`, also run:
   ```bash
   npm --prefix Tests install --no-save esbuild-wasm
   node Tests/esbuild_preview_test.mjs
   ```
6. Update `CHANGELOG.md` and `PROJECT_CONTEXT.md` when adding user-facing features or architectural changes.

## Commit Convention

Use Conventional Commits:
- `feat:` new functionality
- `fix:` bug fix
- `docs:` documentation updates
- `test:` test additions or fixes
- `chore:` maintenance, CI, or dependency updates

## Reporting Issues

Use the GitHub Issue Templates and include your iPad model, iPadOS version, T3Pad version, whether you used `iPad Direct` or the PC Host Bridge, and sanitized steps to reproduce (redact tokens and private IPs).
