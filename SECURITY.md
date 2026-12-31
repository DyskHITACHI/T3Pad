# Security Policy

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.
Use GitHub's **Private Vulnerability Reporting** ("Security" tab -> "Report a vulnerability") on `DyskHITACHI/T3Pad`.

Include:
- Affected component (`iPad Direct`, `bridge/t3pad_bridge.py`, `scripts/pc_remote_desktop_server.py`, `preview-harness.html`, `v86` sandbox, or CI workflow)
- Steps to reproduce or proof of concept
- Potential impact

## Security Model

- **Device secrets:** API keys, OAuth tokens, and GitHub PATs are stored in Apple **Keychain**, never in source files or plain `UserDefaults`.
- **PC Host Bridge (`bridge/t3pad_bridge.py`):** Requires 6-digit PIN pairing to obtain a random Bearer token checked via `hmac.compare_digest`. Designed strictly for **trusted LAN or encrypted VPN (Tailscale / WireGuard)** — do not port-forward it to the public internet without a TLS reverse proxy.
- **Remote Desktop Server (`scripts/pc_remote_desktop_server.py`):** Requires a random Bearer token (`hmac.compare_digest`). Use exclusively over LAN or VPN.
- **Live Preview (`LocalHTTPServer.swift` + `preview-harness.html`):** Binds only to `127.0.0.1` inside the app sandbox with explicit Content Security Policy rules.
- **No telemetry:** T3Pad sends no analytics to the author. Network calls go only to the AI/GitHub providers or self-hosted bridge URLs you explicitly configure.
- **CI hygiene:** Automated checks fail if private LAN IPs or token patterns are accidentally committed.
