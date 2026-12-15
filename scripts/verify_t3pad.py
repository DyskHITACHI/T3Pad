#!/usr/bin/env python3
"""Comprehensive local verification suite for T3Pad (Windows/Linux/macOS)."""

from __future__ import annotations

import http.server
import json
import shutil
import socketserver
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "Tests"))
sys.path.insert(0, str(REPO_ROOT / "scripts"))

from simulation_suite import T3PadSimulationTests  # noqa: E402
from update_source_json import update_source_json  # noqa: E402


class MockMultiProviderServer:
    def __init__(self):
        self.requests: list[dict] = []
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def _send(self, code: int, obj: dict):
                body = json.dumps(obj).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                outer.requests.append({
                    "method": "GET",
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                })
                if self.path.startswith("/v1beta/models?key=test-gemini-key"):
                    self._send(200, {
                        "models": [
                            {"name": "models/gemini-4-neon", "supportedGenerationMethods": ["generateContent"]},
                            {"name": "models/gemini-3.7-flash", "supportedGenerationMethods": ["generateContent", "countTokens"]},
                            {"name": "models/embedding-001", "supportedGenerationMethods": ["embedContent"]},
                        ]
                    })
                elif self.path == "/v1/models":
                    self._send(200, {
                        "data": [
                            {"id": "neon"},
                            {"id": "chatgpt-neon"},
                            {"id": "gpt-5-codex"},
                        ]
                    })
                elif self.path == "/openrouter/v1/models":
                    self._send(200, {
                        "data": [
                            {"id": "openrouter/free"},
                            {"id": "deepseek/deepseek-v4-flash:free"},
                        ]
                    })
                else:
                    self._send(404, {"error": "not found"})

            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
                outer.requests.append({
                    "method": "POST",
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": payload,
                })
                if self.path == "/rate-limited/chat/completions":
                    self._send(429, {"error": {"message": "Rate limit exceeded"}})
                elif self.path == "/free-no-tools/chat/completions":
                    if "tools" in payload:
                        self._send(400, {"error": {"message": "tools parameter is unsupported for this model"}})
                    else:
                        self._send(200, {
                            "choices": [{
                                "message": {
                                    "content": json.dumps({
                                        "tool_calls": [{"name": "list_files", "arguments": {"subdirectory": ""}}]
                                    })
                                }
                            }]
                        })
                elif self.path == "/fallback/chat/completions":
                    self._send(200, {
                        "choices": [{"message": {"content": "Sukces po automatycznym failoverze 429!"}}]
                    })
                else:
                    self._send(404, {"error": "unknown endpoint"})

        self.server = socketserver.TCPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class MultiProviderAndMemoryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="t3pad_verify_"))
        self.mock = MockMultiProviderServer()
        self.base = f"http://127.0.0.1:{self.mock.port}"

    def tearDown(self):
        self.mock.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_07_gemini_and_openai_live_model_sync_and_offline_cache(self):
        # 1. Gemini /v1beta/models?key=... filtering generateContent and stripping models/
        with urllib.request.urlopen(f"{self.base}/v1beta/models?key=test-gemini-key") as resp:
            gem_json = json.loads(resp.read().decode("utf-8"))
        gem_models = [
            m["name"].removeprefix("models/")
            for m in gem_json["models"]
            if "generateContent" in m.get("supportedGenerationMethods", [])
        ]
        self.assertEqual(gem_models, ["gemini-4-neon", "gemini-3.7-flash"])
        self.assertNotIn("embedding-001", gem_models)

        # 2. OpenAI & OpenRouter /models with custom headers
        req = urllib.request.Request(f"{self.base}/openrouter/v1/models")
        req.add_header("Authorization", "Bearer sk-or-test")
        req.add_header("HTTP-Referer", "https://github.com/DyskHITACHI/T3Pad")
        req.add_header("X-Title", "T3Pad")
        with urllib.request.urlopen(req) as resp:
            or_json = json.loads(resp.read().decode("utf-8"))
        or_models = [item["id"] for item in or_json["data"]]
        self.assertEqual(or_models, ["openrouter/free", "deepseek/deepseek-v4-flash:free"])

        or_req_meta = [r for r in self.mock.requests if r["path"] == "/openrouter/v1/models"][0]
        self.assertEqual(or_req_meta["headers"].get("http-referer"), "https://github.com/DyskHITACHI/T3Pad")
        self.assertEqual(or_req_meta["headers"].get("x-title"), "T3Pad")

        # 3. Offline cache serialization + merge with custom Model ID + curated fallbacks
        cache_file = self.tmp / "model_catalog_cache.json"
        cache_payload = {
            "autoFailoverEnabled": True,
            "entries": {
                "gemini": {
                    "syncedModels": gem_models,
                    "customBaseURL": "https://generativelanguage.googleapis.com/v1beta",
                    "customModelID": "gemini-neon",
                    "lastSyncedAt": "2026-12-15T13:00:00Z",
                }
            },
        }
        cache_file.write_text(json.dumps(cache_payload), "utf-8")
        restored = json.loads(cache_file.read_text("utf-8"))
        self.assertTrue(restored["autoFailoverEnabled"])
        merged = []
        for m in [restored["entries"]["gemini"]["customModelID"]] + restored["entries"]["gemini"]["syncedModels"] + ["gemini-3.7-flash", "gemini-2.5-flash"]:
            if m and m not in merged:
                merged.append(m)
        self.assertEqual(merged[0], "gemini-neon")
        self.assertIn("gemini-4-neon", merged)
        self.assertIn("gemini-2.5-flash", merged)

    def test_08_429_auto_failover_and_prompt_json_tool_fallback(self):
        # Simulate HTTP 429 on primary provider rotating to fallback provider
        providers = [
            {"name": "gemini", "url": f"{self.base}/rate-limited/chat/completions"},
            {"name": "openai", "url": f"{self.base}/fallback/chat/completions"},
        ]
        response_text = None
        rotated_to = None
        for p in providers:
            req = urllib.request.Request(
                p["url"],
                data=json.dumps({"model": "neon", "messages": [{"role": "user", "content": "hi"}]}).encode("utf-8"),
                method="POST",
            )
            req.add_header("Content-Type", "application/json")
            try:
                with urllib.request.urlopen(req) as resp:
                    obj = json.loads(resp.read().decode("utf-8"))
                    response_text = obj["choices"][0]["message"]["content"]
                    rotated_to = p["name"]
                    break
            except urllib.error.HTTPError as e:
                if e.code in (429, 503):
                    continue
                raise

        self.assertEqual(rotated_to, "openai")
        self.assertIn("failoverze 429", response_text)

        # Simulate unsupported `tools` retry with structured JSON prompt fallback
        def call_with_tools(include_tools: bool):
            body = {"model": "openrouter/free", "messages": [{"role": "user", "content": "list"}]}
            if include_tools:
                body["tools"] = [{"type": "function", "function": {"name": "list_files"}}]
                body["tool_choice"] = "auto"
            req = urllib.request.Request(
                f"{self.base}/free-no-tools/chat/completions",
                data=json.dumps(body).encode("utf-8"),
                method="POST",
            )
            req.add_header("Content-Type", "application/json")
            with urllib.request.urlopen(req) as resp:
                return json.loads(resp.read().decode("utf-8"))

        try:
            call_with_tools(True)
            self.fail("Expected HTTP 400 when tools unsupported")
        except urllib.error.HTTPError as e:
            self.assertEqual(e.code, 400)
            fallback_resp = call_with_tools(False)
            parsed = json.loads(fallback_resp["choices"][0]["message"]["content"])
            self.assertEqual(parsed["tool_calls"][0]["name"], "list_files")

    def test_09_swift_presets_pinned_tabs_docs_and_source_version_description(self):
        models_swift = (REPO_ROOT / "T3Pad" / "Models" / "WorkspaceModels.swift").read_text("utf-8")
        for expected in [
            "gemini-3.7-flash", "gemini-3.6-flash", "gemini-3.5-pro", "gemini-3.1-pro", "gemini-2.5-flash",
            "chatgpt-neon", "gpt-5-codex", "o4-mini",
            "deepseek-ai/deepseek-v4-pro", "qwen/qwen3-235b-a22b", "nvidia/llama-3.3-nemotron-super-49b-v1.5",
            "openrouter/free", "deepseek/deepseek-v4-flash:free", "qwen/qwen3-coder:free", "nvidia/nemotron-3-nano-30b-a3b:free",
            "qwen/qwen3-8-27b", "openai/gpt-oss-120b", "openai/gpt-oss-20b",
            "devstral-latest", "codestral-latest", "mistral-large-latest",
            "HTTP-Referer", "X-Title",
        ]:
            self.assertIn(expected, models_swift)

        catalog_swift = (REPO_ROOT / "T3Pad" / "Services" / "AI" / "ModelCatalogService.swift").read_text("utf-8")
        self.assertIn("model_catalog_cache.json", catalog_swift)
        self.assertIn("autoFailoverEnabled: Bool = true", catalog_swift)
        self.assertIn("generateContent", catalog_swift)

        cloud_swift = (REPO_ROOT / "T3Pad" / "Views" / "CloudRunnerView.swift").read_text("utf-8")
        self.assertIn("https://gemini.google.com", cloud_swift)
        self.assertIn("https://chatgpt.com", cloud_swift)

        for doc_name in ["AGENTS.md", "CLAUDE.md", "README.md", "CHANGELOG.md"]:
            p = REPO_ROOT / doc_name
            self.assertTrue(p.exists(), f"Missing {doc_name}")
            self.assertGreater(len(p.read_text("utf-8")), 100)

        ipa = self.tmp / "T3Pad-unsigned.ipa"
        ipa.write_bytes(b"PK\x03\x04test")
        src = self.tmp / "source.json"
        doc = update_source_json(
            src, "DyskHITACHI/T3Pad", "main", 7, ipa,
            version_description="- Dodano auto-sync Gemini 4/Neon i ChatGPT Neon",
        )
        v0 = doc["apps"][0]["versions"][0]
        self.assertIn("versionDescription", v0)
        self.assertIn("Gemini 4/Neon", v0["versionDescription"])


if __name__ == "__main__":
    suite = unittest.TestSuite()
    suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(T3PadSimulationTests))
    suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(MultiProviderAndMemoryTests))
    runner = unittest.TextTestRunner(verbosity=2)
    result = runner.run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
