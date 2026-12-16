import base64
import difflib
import http.server
import json
import os
import plistlib
import re
import shutil
import socketserver
import tempfile
import threading
import unittest
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
T3PAD_DIR = REPO_ROOT / "T3Pad"
MAX_TEXT_FILE_BYTES = 500 * 1024
MAX_AGENT_READ_LINES = 250
BINARY_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".wasm",
    ".mp4", ".mov", ".zip", ".ipa", ".pdf", ".bin"
}


class SimulatedWorkspaceTools:
    """Faithful Python mirror of WorkspaceFileActor for Windows verification."""

    def __init__(self, root: Path):
        self.root = root.resolve()
        self.root.mkdir(parents=True, exist_ok=True)

    def resolve_safe(self, rel_path: str) -> Path:
        cleaned = rel_path.strip().replace("\\", "/").lstrip("/")
        target = (self.root / cleaned).resolve()
        if target != self.root and not str(target).startswith(str(self.root) + os.sep):
            raise PermissionError(f"Path traversal blocked: {rel_path}")
        return target

    def list_files(self, subdirectory: str = "") -> list[dict]:
        base = self.resolve_safe(subdirectory)
        items = []
        for p in sorted(base.rglob("*")):
            rel = p.relative_to(self.root).as_posix()
            if rel.startswith(".t3pad_") or "/.t3pad_" in rel:
                continue
            items.append({
                "path": rel,
                "is_dir": p.is_dir(),
                "size": 0 if p.is_dir() else p.stat().st_size,
                "is_binary": p.is_file() and p.suffix.lower() in BINARY_EXTENSIONS,
            })
        return items

    def read_file(self, path: str, start_line: int = 1, end_line: int | None = None) -> str:
        target = self.resolve_safe(path)
        if not target.exists():
            raise FileNotFoundError(path)
        if target.suffix.lower() in BINARY_EXTENSIONS:
            raise ValueError(f"Binary blocked (6 GB RAM guard): {path}")
        size = target.stat().st_size
        if size > MAX_TEXT_FILE_BYTES:
            raise ValueError(f"File exceeds 500 KB limit: {size}")
        raw = target.read_bytes()
        if b"\x00" in raw[:4096]:
            raise ValueError(f"Binary null byte detected: {path}")
        lines = raw.decode("utf-8").splitlines()
        s = max(1, start_line)
        e = min(len(lines), end_line if end_line is not None else s + MAX_AGENT_READ_LINES - 1)
        e = min(e, s + MAX_AGENT_READ_LINES - 1)
        return "\n".join(f"{i}: {lines[i - 1]}" for i in range(s, e + 1))

    def write_file(self, path: str, content: str) -> str:
        target = self.resolve_safe(path)
        old = target.read_text("utf-8") if target.exists() else ""
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, "utf-8")
        return "\n".join(difflib.unified_diff(
            old.splitlines(), content.splitlines(),
            fromfile=f"a/{path}", tofile=f"b/{path}", lineterm=""
        ))

    def patch_file(self, path: str, target: str, replacement: str) -> str:
        target_path = self.resolve_safe(path)
        old = target_path.read_text("utf-8")
        if target not in old:
            raise ValueError("Target not found")
        updated = old.replace(target, replacement, 1)
        target_path.write_text(updated, "utf-8")
        return "\n".join(difflib.unified_diff(
            old.splitlines(), updated.splitlines(),
            fromfile=f"a/{path}", tofile=f"b/{path}", lineterm=""
        ))

    def delete_file(self, path: str) -> str:
        target = self.resolve_safe(path)
        old = target.read_text("utf-8") if target.exists() else ""
        target.unlink()
        return "\n".join(difflib.unified_diff(
            old.splitlines(), [], fromfile=f"a/{path}", tofile=f"b/{path}", lineterm=""
        ))

    def search_text(self, query: str) -> list[str]:
        hits = []
        for item in self.list_files():
            if item["is_dir"] or item["is_binary"] or item["size"] > MAX_TEXT_FILE_BYTES:
                continue
            p = self.resolve_safe(item["path"])
            for idx, line in enumerate(p.read_text("utf-8").splitlines(), 1):
                if query.lower() in line.lower():
                    hits.append(f"{item['path']}:{idx}: {line.strip()}")
        return hits

    def fetch_web_asset(self, url: str, save_path: str | None = None) -> str:
        with urllib.request.urlopen(url, timeout=5) as resp:
            data = resp.read()
        if save_path:
            target = self.resolve_safe(save_path)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            return f"Saved {len(data)} bytes to {save_path}"
        return data.decode("utf-8")


class MockGitHubServer:
    def __init__(self):
        self.captured = {"blobs": [], "trees": [], "commits": [], "refs": []}
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def _send(self, code, obj):
                body = json.dumps(obj).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                if self.path.startswith("/repos/o/r/git/trees/"):
                    self._send(200, {
                        "tree": [
                            {"path": "src/App.tsx", "type": "blob", "sha": "blob1", "size": 32},
                            {"path": "README.md", "type": "blob", "sha": "blob2", "size": 12},
                        ]
                    })
                elif self.path == "/repos/o/r/git/blobs/blob1":
                    self._send(200, {"content": base64.b64encode(b"export const x = 1;").decode()})
                elif self.path == "/repos/o/r/git/blobs/blob2":
                    self._send(200, {"content": base64.b64encode(b"# Demo Repo\n").decode()})
                elif self.path == "/repos/o/r/git/ref/heads/main":
                    self._send(200, {"object": {"sha": "commit0"}})
                elif self.path == "/repos/o/r/git/commits/commit0":
                    self._send(200, {"tree": {"sha": "tree0"}})
                elif self.path == "/assets/sample.json":
                    self._send(200, {"status": "ok", "from": "local-sim"})
                else:
                    self._send(404, {"error": self.path})

            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
                if self.path == "/repos/o/r/git/blobs":
                    outer.captured["blobs"].append(payload)
                    self._send(201, {"sha": f"newblob{len(outer.captured['blobs'])}"})
                elif self.path == "/repos/o/r/git/trees":
                    outer.captured["trees"].append(payload)
                    self._send(201, {"sha": "newtree1"})
                elif self.path == "/repos/o/r/git/commits":
                    outer.captured["commits"].append(payload)
                    self._send(201, {"sha": "newcommit1"})
                else:
                    self._send(404, {"error": self.path})

            def do_PATCH(self):
                length = int(self.headers.get("Content-Length", "0"))
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
                outer.captured["refs"].append(payload)
                self._send(200, {"object": {"sha": payload["sha"]}})

        self.server = socketserver.TCPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class T3PadSimulationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="t3pad_sim_"))
        self.tools = SimulatedWorkspaceTools(self.tmp / "workspace")
        self.mock_gh = MockGitHubServer()

    def tearDown(self):
        self.mock_gh.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_01_agent_tool_calling_loop_and_memory_guards(self):
        # Simulated LLM multi-step JSON tool-calling sequence
        tool_calls = [
            {"name": "write_file", "args": {"path": "src/App.tsx", "content": "export function App() { return 1; }\n"}},
            {"name": "read_file", "args": {"path": "src/App.tsx", "start_line": 1, "end_line": 50}},
            {"name": "patch_file", "args": {"path": "src/App.tsx", "target": "return 1;", "replacement": "return 42;"}},
            {"name": "search_text", "args": {"query": "return 42"}},
            {"name": "fetch_web_asset", "args": {"url": f"http://127.0.0.1:{self.mock_gh.port}/assets/sample.json", "save_path": "data/sample.json"}},
            {"name": "list_files", "args": {}},
        ]
        results = []
        for call in tool_calls:
            fn = getattr(self.tools, call["name"])
            results.append(fn(**call["args"]))

        self.assertIn("1: export function App() { return 1; }", results[1])
        self.assertIn("-export function App() { return 1; }", results[2])
        self.assertIn("+export function App() { return 42; }", results[2])
        self.assertTrue(any("src/App.tsx:1:" in hit for hit in results[3]))
        self.assertIn("Saved", results[4])
        self.assertTrue((self.tools.root / "data/sample.json").exists())

        # Verify 500 KB guard & binary guard & path traversal block
        (self.tools.root / "huge.txt").write_bytes(b"a" * (MAX_TEXT_FILE_BYTES + 10))
        with self.assertRaises(ValueError):
            self.tools.read_file("huge.txt")
        (self.tools.root / "icon.png").write_bytes(b"\x89PNG\r\n\x1a\n\x00\x00")
        with self.assertRaises(ValueError):
            self.tools.read_file("icon.png")
        with self.assertRaises(PermissionError):
            self.tools.read_file("../escape.txt")

        # Verify delete_file diff
        del_diff = self.tools.delete_file("data/sample.json")
        self.assertIn("--- a/data/sample.json", del_diff)
        self.assertFalse((self.tools.root / "data/sample.json").exists())

    def test_02_checkpoint_serialization_and_resume(self):
        ckpt_path = self.tmp / "checkpoints" / "orchestrator_snapshot.json"
        ckpt_path.parent.mkdir(parents=True, exist_ok=True)
        snapshot = {
            "tasks": [{"id": "task-1", "status": "inProgress", "title": "Refaktor App.tsx"}],
            "messages": [{"role": "user", "content": "Zaktualizuj komponent"}],
            "queuedTaskIDs": ["task-2"],
            "activeCheckpoint": {
                "taskID": "task-1",
                "projectID": "proj-1",
                "iteration": 3,
                "turns": [
                    {"role": "user", "text": "Zaktualizuj komponent", "toolCalls": [], "toolOutputs": []},
                    {"role": "assistant", "text": "", "toolCalls": [{"id": "c1", "name": "read_file", "argumentsJSON": "{}"}], "toolOutputs": []},
                ],
                "collectedDiffs": [{"relativePath": "src/App.tsx", "additions": 2, "deletions": 1}],
                "touchedFiles": ["src/App.tsx"],
                "updatedAt": "2026-12-14T22:00:00Z",
            },
            "savedAt": "2026-12-14T22:00:00Z",
        }
        tmp_file = ckpt_path.with_suffix(".tmp")
        tmp_file.write_text(json.dumps(snapshot, ensure_ascii=False, indent=2), "utf-8")
        tmp_file.replace(ckpt_path)

        restored = json.loads(ckpt_path.read_text("utf-8"))
        self.assertEqual(restored["activeCheckpoint"]["iteration"], 3)
        self.assertEqual(restored["activeCheckpoint"]["touchedFiles"], ["src/App.tsx"])
        self.assertEqual(restored["queuedTaskIDs"], ["task-2"])

    def test_03_github_tree_pull_and_multifile_commit_payload(self):
        base = f"http://127.0.0.1:{self.mock_gh.port}"
        tree = json.loads(urllib.request.urlopen(f"{base}/repos/o/r/git/trees/main?recursive=1").read())
        self.assertEqual(len(tree["tree"]), 2)
        for entry in tree["tree"]:
            blob = json.loads(urllib.request.urlopen(f"{base}/repos/o/r/git/blobs/{entry['sha']}").read())
            content = base64.b64decode(blob["content"]).decode("utf-8")
            self.tools.write_file(entry["path"], content)

        # Modify one file, add one file, delete README.md
        self.tools.write_file("src/App.tsx", "export const x = 99;")
        self.tools.write_file("src/New.ts", "export const ok = true;")
        self.tools.delete_file("README.md")

        def api(method, path, payload=None):
            data = json.dumps(payload).encode("utf-8") if payload is not None else None
            req = urllib.request.Request(f"{base}{path}", data=data, method=method)
            req.add_header("Content-Type", "application/json")
            with urllib.request.urlopen(req) as resp:
                return json.loads(resp.read())

        ref = api("GET", "/repos/o/r/git/ref/heads/main")
        commit0 = api("GET", f"/repos/o/r/git/commits/{ref['object']['sha']}")
        tree_entries = []
        for rel in ["src/App.tsx", "src/New.ts"]:
            raw = (self.tools.root / rel).read_bytes()
            b = api("POST", "/repos/o/r/git/blobs", {"content": base64.b64encode(raw).decode(), "encoding": "base64"})
            tree_entries.append({"path": rel, "mode": "100644", "type": "blob", "sha": b["sha"]})
        tree_entries.append({"path": "README.md", "mode": "100644", "type": "blob", "sha": None})

        new_tree = api("POST", "/repos/o/r/git/trees", {"base_tree": commit0["tree"]["sha"], "tree": tree_entries})
        new_commit = api("POST", "/repos/o/r/git/commits", {
            "message": "Multi-file push from T3Pad",
            "tree": new_tree["sha"],
            "parents": [ref["object"]["sha"]],
        })
        api("PATCH", "/repos/o/r/git/refs/heads/main", {"sha": new_commit["sha"]})

        self.assertEqual(len(self.mock_gh.captured["blobs"]), 2)
        self.assertEqual(self.mock_gh.captured["trees"][0]["tree"][-1]["sha"], None)
        self.assertEqual(self.mock_gh.captured["refs"][0]["sha"], "newcommit1")

    def test_04_info_plist_project_yml_and_workflows_audit(self):
        # 1. Info.plist XML & required iPadOS 26/27 keys
        plist_data = plistlib.loads((T3PAD_DIR / "Info.plist").read_bytes())
        self.assertTrue(plist_data.get("UIFileSharingEnabled"))
        self.assertTrue(plist_data.get("LSSupportsOpeningDocumentsInPlace"))
        self.assertIn("UILaunchScreen", plist_data)
        self.assertNotIn("UIRequiresFullScreen", plist_data)
        self.assertNotIn("UIDesignRequiresCompatibility", plist_data)

        bg_ids = plist_data.get("BGTaskSchedulerPermittedIdentifiers", [])
        self.assertTrue(any(i.startswith("$(PRODUCT_BUNDLE_IDENTIFIER).") for i in bg_ids), bg_ids)
        self.assertIn("$(PRODUCT_BUNDLE_IDENTIFIER).agentTask", bg_ids)
        self.assertIn("$(PRODUCT_BUNDLE_IDENTIFIER).mediaExport", bg_ids)
        self.assertEqual(set(plist_data.get("UIBackgroundModes", [])), {"processing", "fetch"})
        self.assertTrue(plist_data.get("NSAppTransportSecurity", {}).get("NSAllowsLocalNetworking"))

        # 2. project.yml checks (deploymentTarget 26.0, Swift 6 complete concurrency, no ld_classic)
        proj_yml = (REPO_ROOT / "project.yml").read_text("utf-8")
        self.assertIn('iOS: "26.0"', proj_yml)
        self.assertIn('SWIFT_VERSION: "6.0"', proj_yml)
        self.assertIn("SWIFT_STRICT_CONCURRENCY: complete", proj_yml)
        self.assertNotIn("ld_classic", proj_yml)

        # 3. GitHub Actions workflow checks (no invalid job-level secrets if, CODE_SIGNING_ALLOWED=NO, OTA source.json)
        wf = (REPO_ROOT / ".github" / "workflows" / "build-ipa.yml").read_text("utf-8")
        self.assertIn("CODE_SIGNING_ALLOWED=NO", wf)
        self.assertIn("CURRENT_PROJECT_VERSION=\"${{ github.run_number }}\"", wf)
        self.assertIn("source.json", wf)
        self.assertIn("[skip ci]", wf)
        self.assertIn("xcodegen generate", wf)
        self.assertIn("T3Pad-unsigned.ipa", wf)
        self.assertIn("Payload", wf)
        for line in wf.splitlines():
            stripped = line.strip()
            if stripped.startswith("if:"):
                self.assertNotIn("secrets.", stripped, f"Invalid GitHub Actions job/step if referencing secrets: {stripped}")

        # 4. Asset catalog JSON checks
        for json_file in (T3PAD_DIR / "Assets.xcassets").rglob("*.json"):
            json.loads(json_file.read_text("utf-8"))

    def test_06_sidestore_source_json_generator(self):
        import sys
        sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from update_source_json import update_source_json

        ipa_path = self.tmp / "T3Pad-unsigned.ipa"
        ipa_path.write_bytes(b"PK\x03\x04" + b"0" * 1234)
        source_path = self.tmp / "source.json"

        doc1 = update_source_json(source_path, "demo/T3Pad", "main", 1, ipa_path)
        doc2 = update_source_json(source_path, "demo/T3Pad", "main", 2, ipa_path)

        app = doc2["apps"][0]
        self.assertEqual(app["bundleIdentifier"], "com.t3pad.app")
        self.assertEqual(app["size"], 1238)
        self.assertEqual(len(app["versions"]), 2)
        self.assertEqual(app["versions"][0]["version"], "1.0.2")
        self.assertEqual(app["versions"][0]["buildVersion"], "2")
        self.assertEqual(app["versions"][0]["minOSVersion"], "26.0")
        self.assertEqual(
            app["versions"][0]["downloadURL"],
            "https://github.com/demo/T3Pad/releases/download/v1.0.2/T3Pad-unsigned.ipa",
        )
        self.assertEqual(doc1["apps"][0]["bundleIdentifier"], app["bundleIdentifier"])

    def test_05_swift_6_and_ipados_27_static_source_audit(self):
        swift_files = list(T3PAD_DIR.rglob("*.swift"))
        self.assertGreaterEqual(len(swift_files), 18)

        forbidden_patterns = [
            (r"UIApplication\.shared\.statusBar", "Deprecated UIApplication status bar API"),
            (r"\.exportAsynchronously\s*\(", "Deprecated AVAssetExportSession.exportAsynchronously"),
            (r"NSBundleResourceRequest", "Deprecated On-Demand Resources"),
            (r"import\s+FoundationModels", "FoundationModels unsupported on A16 / 6 GB RAM"),
            (r"UIDesignRequiresCompatibility", "Removed Xcode 27 Liquid Glass opt-out"),
            (r"UIRequiresFullScreen", "Deprecated in iPadOS 26/27"),
            (r"com\.apple\.developer\.background-tasks\.continued-processing\.gpu", "Restricted GPU entitlement breaks SideStore"),
            (r"\.foregroundStyle\(\s*\.accent\s*\)", "Invalid SwiftUI ShapeStyle .accent (use Color.accentColor)"),
            (r"\block\.(lock|unlock)\(\)", "Raw NSLock lock/unlock disallowed in Swift 6 async; use lock.withLock"),
            (r"selectedProvider\s*=\s*\.openAI\b", "AIProvider enum case is .openai (lowercase)"),
        ]

        for sf in swift_files:
            content = sf.read_text("utf-8")
            for pattern, reason in forbidden_patterns:
                self.assertIsNone(re.search(pattern, content), f"{sf.name}: {reason}")
            # Verify balanced curly braces with a proper Swift string/comment lexer
            opens = closes = 0
            i, n = 0, len(content)
            in_str = False
            in_ml_str = False
            in_line_comment = False
            in_block_comment = False
            while i < n:
                ch = content[i]
                nxt = content[i:i + 2]
                nxt3 = content[i:i + 3]
                if in_line_comment:
                    if ch == "\n":
                        in_line_comment = False
                    i += 1
                elif in_block_comment:
                    if nxt == "*/":
                        in_block_comment = False
                        i += 2
                    else:
                        i += 1
                elif in_ml_str:
                    if ch == "\\" and i + 1 < n:
                        i += 2
                    elif nxt3 == '"""':
                        in_ml_str = False
                        i += 3
                    else:
                        i += 1
                elif in_str:
                    if ch == "\\" and i + 1 < n:
                        i += 2
                    elif ch == '"':
                        in_str = False
                        i += 1
                    else:
                        i += 1
                else:
                    if nxt == "//":
                        in_line_comment = True
                        i += 2
                    elif nxt == "/*":
                        in_block_comment = True
                        i += 2
                    elif nxt3 == '"""':
                        in_ml_str = True
                        i += 3
                    elif ch == '"':
                        in_str = True
                        i += 1
                    else:
                        if ch == "{":
                            opens += 1
                        elif ch == "}":
                            closes += 1
                        i += 1
            self.assertEqual(opens, closes, f"Unbalanced braces in {sf.name}: {opens} != {closes}")

    def test_07_pc_bridge_zero_reauth_and_usage(self):
        import datetime
        import sys
        import threading
        import urllib.request
        sys.path.insert(0, str(REPO_ROOT / "bridge"))
        import t3pad_bridge as bridge

        ud = self.tmp / "t3_userdata"
        ud.mkdir(parents=True, exist_ok=True)
        (ud / "usage-summary-cache-v1.json").write_text(
            json.dumps({
                "entries": [{
                    "summary": {
                        "buckets": [{
                            "day": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d"),
                            "provider": "antigravity",
                            "model": "gemini-4-hydrogen",
                            "costUsd": 12.5,
                            "cacheSavingsUsd": 4.2,
                            "sessions": 3,
                            "totals": {"uncachedInputTokens": 1000, "cachedInputTokens": 4000, "outputTokens": 500},
                            "categoryCostUsd": {"input": 5.0, "cacheRead": 2.5, "output": 5.0},
                        }]
                    }
                }]
            }),
            encoding="utf-8",
        )

        auth = bridge.load_or_create_auth(ud, fixed_pin="123456")
        self.assertEqual(auth["pin"], "123456")

        roster_ids = {m["id"] for m in bridge.build_model_roster(ud)}
        for expected_model in ("gemini-4-hydrogen", "gemini-4-neon", "gpt-6-luna", "claude-opus-5-5"):
            self.assertIn(expected_model, roster_ids)

        badges = [a["badge"] for a in bridge.build_accounts(ud)]
        self.assertEqual(badges, ["AN", "A2", "A3", "CO", "C2", "Claude"])

        # Traversal protection check
        proj_root = self.tmp / "sample_pc_proj"
        proj_root.mkdir(exist_ok=True)
        with self.assertRaises(PermissionError):
            bridge.safe_resolve_path(proj_root, "../../outside.txt")

        # Ephemeral HTTP test for /api/pair, /api/bootstrap, /api/usage
        server = bridge.BridgeHTTPServer(("127.0.0.1", 0), bridge.make_handler(ud, auth))
        port = server.server_address[1]
        t = threading.Thread(target=server.serve_forever, daemon=True)
        t.start()
        try:
            pair_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/pair",
                data=json.dumps({"pin": "123456"}).encode("utf-8"),
                method="POST",
            )
            pair_res = json.loads(urllib.request.urlopen(pair_req).read().decode("utf-8"))
            tok = pair_res["token"]
            self.assertTrue(tok)

            boot_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/bootstrap",
                headers={"Authorization": f"Bearer {tok}"},
            )
            boot_res = json.loads(urllib.request.urlopen(boot_req).read().decode("utf-8"))
            self.assertEqual([a["badge"] for a in boot_res["accounts"]], ["AN", "A2", "A3", "CO", "C2", "Claude"])

            usage_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/usage?days=7",
                headers={"Authorization": f"Bearer {tok}"},
            )
            usage_res = json.loads(urllib.request.urlopen(usage_req).read().decode("utf-8"))
            self.assertEqual(usage_res["headlineTotalTokens"], 5500)
            self.assertAlmostEqual(usage_res["headlineCostUsd"], 12.5, places=4)

            oauth_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/oauth-sessions",
                headers={"Authorization": f"Bearer {tok}"},
            )
            oauth_res = json.loads(urllib.request.urlopen(oauth_req).read().decode("utf-8"))
            self.assertIn("oauthSessions", oauth_res)
        finally:
            server.shutdown()
            server.server_close()

    def test_08_ipad_direct_oauth_and_3mode_layout_audit(self):
        oauth_swift = (T3PAD_DIR / "Services" / "AI" / "OAuthSessionService.swift").read_text("utf-8")
        self.assertIn("refresh_token", oauth_swift)
        self.assertIn("oauth2.googleapis.com/token", oauth_swift)
        self.assertIn("auth.openai.com/oauth/token", oauth_swift)

        new_proj = (T3PAD_DIR / "Views" / "NewProjectSheet.swift").read_text("utf-8")
        self.assertIn("Documents/Projects", new_proj)

        sidebar = (T3PAD_DIR / "Views" / "WorkspaceSidebarView.swift").read_text("utf-8")
        for needle in ["+ Nowy projekt", 'Section("Przypięte")', 'Section("iPad")', 'Text("z t3code")', "Pliki i projekty z iPada"]:
            self.assertIn(needle, sidebar)

        code_view = (T3PAD_DIR / "Views" / "CodeAndAgentView.swift").read_text("utf-8")
        self.assertIn("iPad Direct", code_view)
        self.assertIn("PC Host", code_view)
        self.assertIn("DragGesture", code_view)

        root_view = (T3PAD_DIR / "Views" / "RootSplitView.swift").read_text("utf-8")
        self.assertIn("WorkspaceLayoutMode", root_view)
        self.assertIn("nextMode", root_view)

        llm_client = (T3PAD_DIR / "Services" / "AI" / "LLMClient.swift").read_text("utf-8")
        self.assertIn("https://chatgpt.com/backend-api/codex/responses", llm_client)
        self.assertIn("cloudcode-pa.googleapis.com", llm_client)
        self.assertIn("v1internal:generateContent", llm_client)

        md_view = (T3PAD_DIR / "Views" / "MarkdownBubbleView.swift").read_text("utf-8")
        self.assertIn("UIPasteboard.general.string", md_view)
        self.assertIn("inlineOnlyPreservingWhitespace", md_view)

    def test_09_thought_signature_and_repo_memory_autoload(self):
        llm_client = (T3PAD_DIR / "Services" / "AI" / "LLMClient.swift").read_text("utf-8")
        self.assertIn("thoughtSignature", llm_client)
        self.assertIn("thought_signature", llm_client)
        self.assertIn("skip_thought_signature_validator", llm_client)
        self.assertIn("github_commit_and_push", llm_client)

        orch = (T3PAD_DIR / "Services" / "AI" / "AgentOrchestrator.swift").read_text("utf-8")
        self.assertIn("AGENTS.md", orch)
        self.assertIn("CLAUDE.md", orch)
        self.assertIn("PROJECT_CONTEXT.md", orch)
        self.assertIn("thoughtParts: stepResult.thoughtParts", orch)
        self.assertIn('case "github_commit_and_push":', orch)

        context_doc = (REPO_ROOT / "PROJECT_CONTEXT.md").read_text("utf-8")
        self.assertIn("Zawsze odczytuj cały plik przed modyfikacją", context_doc)
        self.assertIn("github_commit_and_push", context_doc)
        self.assertIn("thoughtSignature", context_doc)

    def test_10_live_status_remote_desktop_v86_and_usage_audit(self):
        # 1. LiveAgentStatusBar + Pause/Resume/Stop + Notifications
        status_bar = (T3PAD_DIR / "Views" / "LiveAgentStatusBar.swift").read_text("utf-8")
        self.assertIn("TimelineView(.periodic", status_bar)
        self.assertIn("togglePause()", status_bar)
        self.assertIn("stopCurrentTask()", status_bar)
        self.assertIn("t3LiquidGlassCard", status_bar)

        orch = (T3PAD_DIR / "Services" / "AI" / "AgentOrchestrator.swift").read_text("utf-8")
        for needle in ("waitIfPausedOrThrowIfCancelled", "stopCurrentTask", "togglePause", "Zadanie zatrzymane przez użytkownika", "TokenUsageStore.shared"):
            self.assertIn(needle, orch)

        notif = (T3PAD_DIR / "Services" / "Notifications" / "CompletionNotificationService.swift").read_text("utf-8")
        self.assertIn(".timeSensitive", notif)
        self.assertIn("nonisolated func userNotificationCenter", notif)
        self.assertIn("beginBackgroundTask", notif)

        # 2. Pulpit PC + Python Remote Desktop Server
        rdp_client = (T3PAD_DIR / "Services" / "RemoteDesktop" / "RemoteDesktopClient.swift").read_text("utf-8")
        self.assertIn("URLSessionWebSocketTask", rdp_client)
        self.assertIn("/frame.jpg", rdp_client)
        self.assertIn("sendHotkey", rdp_client)

        rdp_view = (T3PAD_DIR / "Views" / "RemoteDesktopView.swift").read_text("utf-8")
        self.assertIn("MagnificationGesture", rdp_view)
        self.assertIn("noVNC Web", rdp_view)

        rdp_py = (REPO_ROOT / "scripts" / "pc_remote_desktop_server.py").read_text("utf-8")
        self.assertIn("execute_control_event", rdp_py)
        self.assertIn("capture_jpeg_frame", rdp_py)
        compile(rdp_py, str(REPO_ROOT / "scripts" / "pc_remote_desktop_server.py"), "exec")

        # 3. Windows v86 Offline Sandbox + Root Toolbar
        win_view = (T3PAD_DIR / "Views" / "WindowsSandboxView.swift").read_text("utf-8")
        for needle in ("t3v86", "libv86.js", "v86.wasm", "seabios.bin", "vgabios.bin", "V86Exchange"):
            self.assertIn(needle, win_view)

        root_view = (T3PAD_DIR / "Views" / "RootSplitView.swift").read_text("utf-8")
        self.assertIn('"desktopcomputer"', root_view)
        self.assertIn('"macwindow"', root_view)
        self.assertIn("RemoteDesktopView()", root_view)
        self.assertIn("WindowsSandboxView()", root_view)

        # 4. UsageView + TokenUsageStore (3 environments + Gist/iCloud sync)
        usage_view = (T3PAD_DIR / "Views" / "UsageView.swift").read_text("utf-8")
        self.assertIn("UsageEnvironmentScope", usage_view)
        self.assertIn("Limity kont", usage_view)

        usage_store = (T3PAD_DIR / "Services" / "Analytics" / "TokenUsageStore.swift").read_text("utf-8")
        for needle in ("PC (t3code)", "Tylko iPad (iPad Direct)", "Łącznie + Limity", "t3pad-usage-sync.json", "NSUbiquitousKeyValueStore"):
            self.assertIn(needle, usage_store)

        bridge_py = (REPO_ROOT / "bridge" / "t3pad_bridge.py").read_text("utf-8")
        self.assertIn("push_usage_snapshot_to_github_gist", bridge_py)
        compile(bridge_py, str(REPO_ROOT / "bridge" / "t3pad_bridge.py"), "exec")


if __name__ == "__main__":
    unittest.main(verbosity=2)
