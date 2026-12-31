# T3Pad Setup & Troubleshooting Guide

## 1. Install on iPadOS 26 / 27

### Option A: SideStore / AltStore OTA (recommended)
1. Install SideStore (or LiveContainer) on your iPad.
2. Go to **Sources** -> **+** and add:
   ```text
   https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json
   ```
3. Install **T3Pad** (`com.t3pad.app`). Subsequent CI releases update in place while preserving `Documents/Projects` and Keychain secrets.

### Option B: Manual IPA
Download the latest `T3Pad-unsigned.ipa` from [Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest) and sideload it with SideStore, AltStore, or Feather/LiveContainer.

---

## 2. Standalone Mode (`iPad Direct`)

No PC is required:
1. Open **Settings** in T3Pad.
2. Select a provider preset (`Gemini`, `OpenAI`, `Anthropic`, `OpenRouter Free`, `NVIDIA NIM`, `Mistral`, or `Custom OpenAI-Compatible`).
3. Enter your API key (saved in Apple Keychain).
4. Optional: add a fine-grained GitHub PAT (`Contents: Read & Write`, optional `Gists: Read & Write` for Usage sync) to pull repos, push commits with `github_commit_and_push`, and sync usage history across devices.
5. Enable **Auto-Failover** (on by default) so `HTTP 429` / `503` responses rotate smoothly to your next configured provider.

---

## 3. Optional PC Host Bridge (LAN / Tailscale)

Start the bridge on your host PC:

```bash
python3 bridge/t3pad_bridge.py --host 0.0.0.0 --port 8787
```

Or on Windows PowerShell:

```powershell
.\bridge\start_bridge.ps1 -Port 8787
```

Note the **6-digit pairing PIN** printed in the console. In **T3Pad -> Settings**:
- Set **Bridge URL** to `http://<YOUR_PC_LAN_OR_TAILSCALE_IP>:8787` (example placeholder: `http://192.0.2.10:8787`).
- Enter the **6-digit PIN** and tap **Pair**.

> **Security tip:** For off-LAN use, connect both your PC and iPad to **Tailscale** or **WireGuard** and use the private VPN IP or MagicDNS hostname. Never expose port `8787` or `6080` directly to the internet.

---

## 4. Optional Remote Desktop Bridge (`Pulpit PC`)

Run the screen/input bridge on Windows:

```bash
python scripts/pc_remote_desktop_server.py --host 0.0.0.0 --port 8790
```

Configure the host IP, port, and generated Bearer token in **T3Pad -> Settings** or the **Pulpit PC** tab. If you already run `noVNC`, you can set its URL (`http://<YOUR_HOST>:6080/vnc.html?autoconnect=true&resize=scale`) as a fallback viewer.

---

## 5. Offline x86 Sandbox (`v86`)

Place your legally obtained `v86` runtime assets and disk images (`.img` / `.iso`, e.g., FreeDOS or KolibriOS) into `On My iPad -> T3Pad -> Application Support/v86` or import them from the **Windows** tab via the document picker. Share files between iPadOS and the guest using the `V86Exchange` folder.

---

## 6. Building Unsigned IPA from Source (macOS / GitHub Actions)

The included workflow [`.github/workflows/build-ipa.yml`](../.github/workflows/build-ipa.yml) runs on `macos-15-intel`:
1. Fetches `esbuild-wasm` via `scripts/fetch-esbuild.sh`.
2. Generates `T3Pad.xcodeproj` using `xcodegen generate --spec project.yml`.
3. Builds unsigned Release arm64 with `CODE_SIGNING_ALLOWED=NO`.
4. Packages `Payload/T3Pad.app` into `T3Pad-unsigned.ipa`, publishes a GitHub Release, and updates `source.json`.

---

## 7. Troubleshooting

| Symptom | Fix |
| :--- | :--- |
| `HTTP 400: missing thought_signature` on Gemini tool loops | Ensure you run T3Pad v1.0.12+ where `LLMClient.swift` preserves `thoughtSignature` across `functionCall` / `functionResponse` turns. |
| Bridge refuses connection | Verify PC firewall allows TCP `8787` on Private/Tailscale network and confirm the exact URL in **Settings**. |
| `esbuild-wasm` test cannot resolve package | Run `npm --prefix Tests install --no-save esbuild-wasm` or export `ESBUILD_WASM_PATH=/path/to/esbuild-wasm`. |
| Preview blank page | Check the `LocalHTTPServer` port badge (`127.0.0.1:8080`) and ensure `index.tsx` or `App.tsx` exists in the active workspace root. |
| App paused in background | iPadOS may suspend long runs when low on RAM; `AgentCheckpointStore` persists task state so you can resume without losing progress. |
