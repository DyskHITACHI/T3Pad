#!/usr/bin/env python3
"""
T3Pad Host Bridge for PC T3 Code (`Desktop` / Windows / macOS / Linux).

Exposes authenticated LAN / Tailscale HTTP endpoints so T3Pad on iPadOS can:
1. Pair once via 6-digit PIN and reuse active PC T3 Code sessions (CO, C2, Claude, AN, A2, A3) with zero re-auth.
2. Synchronize threads (status, Settle, pinned, messages) and local PC projects/files/git diffs in real time.
3. Sync the full T3 Code model roster (Gemini 4 Hydrogen, Gemini 4 Neon, gpt-6-luna, Claude 5.5) & Thinking Levels.
4. Serve Usage analytics (tokens, cost, cache savings, daily series, breakdown) from T3 Code's usage cache.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import hmac
import http.server
import json
import os
import secrets
import socket
import socketserver
import sqlite3
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_USERDATA = Path(os.environ.get("T3_USERDATA_DIR", Path.home() / ".t3" / "userdata"))
AUTH_FILE_NAME = "t3pad_bridge_auth.json"
MAX_TEXT_BYTES = 500 * 1024
NO_WINDOW_KWARGS: dict[str, Any] = {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)} if os.name == "nt" else {}

ACCOUNT_TEMPLATES = [
    {"badge": "AN", "providerInstanceId": "antigravity", "driverKind": "antigravity", "displayName": "Antigravity #1", "accentHex": "#3B82F6"},
    {"badge": "A2", "providerInstanceId": "antigravity_2", "driverKind": "antigravity", "displayName": "Antigravity #2", "accentHex": "#8B5CF6"},
    {"badge": "A3", "providerInstanceId": "antigravity_3", "driverKind": "antigravity", "displayName": "Antigravity #3", "accentHex": "#EC4899"},
    {"badge": "CO", "providerInstanceId": "codex", "driverKind": "codex", "displayName": "Codex #1", "accentHex": "#10B981"},
    {"badge": "C2", "providerInstanceId": "codex_2", "driverKind": "codex", "displayName": "Codex #2", "accentHex": "#14B8A6"},
    {"badge": "Claude", "providerInstanceId": "claudeAgent", "driverKind": "claudeAgent", "displayName": "Claude", "accentHex": "#F59E0B"},
]


def load_or_create_auth(userdata_dir: Path, fixed_pin: str | None = None) -> dict[str, str]:
    userdata_dir.mkdir(parents=True, exist_ok=True)
    auth_path = userdata_dir / AUTH_FILE_NAME
    if auth_path.exists():
        try:
            data = json.loads(auth_path.read_text("utf-8"))
            if data.get("token") and data.get("pin"):
                if fixed_pin:
                    data["pin"] = fixed_pin
                    auth_path.write_text(json.dumps(data, indent=2), "utf-8")
                return data
        except Exception:
            pass
    data = {
        "token": secrets.token_urlsafe(32),
        "pin": fixed_pin or f"{secrets.randbelow(900000) + 100000}",
        "createdAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    }
    auth_path.write_text(json.dumps(data, indent=2), "utf-8")
    return data


def read_json_safe(path: Path, default: Any) -> Any:
    try:
        if path.exists():
            return json.loads(path.read_text("utf-8"))
    except Exception:
        pass
    return default


def badge_for_instance(instance_id: str | None) -> str:
    mapping = {
        "antigravity": "AN",
        "antigravity_2": "A2",
        "antigravity_3": "A3",
        "codex": "CO",
        "codex_2": "C2",
        "claudeAgent": "Claude",
    }
    if not instance_id:
        return "A2"
    if instance_id in mapping:
        return mapping[instance_id]
    if "codex" in instance_id:
        return "CO"
    if "claude" in instance_id:
        return "Claude"
    return "AN"


def build_model_roster(userdata_dir: Path) -> list[dict[str, Any]]:
    manifest_wrap = read_json_safe(userdata_dir / "model-manifest.json", {})
    manifest = manifest_wrap.get("manifest", {}) if isinstance(manifest_wrap, dict) else {}
    providers_map = manifest.get("providers", {}) if isinstance(manifest, dict) else {}

    roster: list[dict[str, Any]] = []
    seen: set[str] = set()

    def add_model(mid: str, name: str, driver: str, default_instance: str, thinking: list[str], fav: bool = False) -> None:
        key = f"{driver}::{mid}"
        if key in seen:
            return
        seen.add(key)
        roster.append({
            "id": mid,
            "name": name,
            "driverKind": driver,
            "providerInstanceId": default_instance,
            "thinkingLevels": thinking,
            "isFavorite": fav,
        })

    # Always ensure flagship models requested by T3Pad + t3code are present at the top
    add_model("gemini-4-hydrogen", "Gemini 4 Hydrogen", "antigravity", "antigravity_2", ["Low", "Medium", "High", "Extra"], True)
    add_model("gemini-4-neon", "Gemini 4 Neon", "antigravity", "antigravity_2", ["Low", "Medium", "High", "Extra"], True)
    add_model("gpt-6-luna", "GPT-6 Luna", "codex", "codex", ["Low", "Medium", "High", "Extra"], True)
    add_model("claude-opus-5-5", "Claude Opus 5.5", "claudeAgent", "claudeAgent", ["Low", "Medium", "High", "Extra"], True)
    add_model("claude-sonnet-5-5", "Claude Sonnet 5.5", "claudeAgent", "claudeAgent", ["Low", "Medium", "High", "Extra"], False)

    for driver, default_inst in [("antigravity", "antigravity_2"), ("codex", "codex"), ("claudeAgent", "claudeAgent")]:
        pdata = providers_map.get(driver, {})
        for m in pdata.get("models", []):
            slug = m.get("slug") or m.get("id")
            label = m.get("name") or slug
            if slug:
                add_model(slug, label, driver, default_inst, ["Low", "Medium", "High", "Extra"], False)

    return roster


def _extract_jwt_account_id(jwt_token: str) -> str:
    try:
        parts = jwt_token.split(".")
        if len(parts) < 2:
            return ""
        pad = parts[1] + "=" * (-len(parts[1]) % 4)
        claims = json.loads(base64.urlsafe_b64decode(pad).decode("utf-8", errors="ignore"))
        auth_obj = claims.get("https://api.openai.com/auth") or {}
        if isinstance(auth_obj, dict) and auth_obj.get("chatgpt_account_id"):
            return str(auth_obj["chatgpt_account_id"])
        return str(claims.get("chatgpt_account_id") or "")
    except Exception:
        return ""


_AG_CLIENT_CACHE: tuple[str, str] | None = None


def _discover_ag_oauth_client(sample_refresh_token: str = "") -> tuple[str, str]:
    global _AG_CLIENT_CACHE
    if _AG_CLIENT_CACHE is not None:
        return _AG_CLIENT_CACHE

    fallback_cid = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"
    agy_path = Path(os.environ.get("LOCALAPPDATA", str(Path.home() / "AppData" / "Local"))) / "agy" / "bin" / "agy.exe"
    if not agy_path.exists():
        return fallback_cid, ""

    try:
        import re
        raw = agy_path.read_bytes()
        cids = sorted(set(c.decode("ascii", errors="ignore") for c in re.findall(rb"[0-9]{9,13}-[a-z0-9]{20,40}\.apps\.googleusercontent\.com", raw)))
        secs = sorted(set(s.decode("ascii", errors="ignore") for s in re.findall(rb"GOCSPX-[A-Za-z0-9_-]{28}", raw)))
        if fallback_cid in cids:
            cids = [fallback_cid] + [c for c in cids if c != fallback_cid]
        if sample_refresh_token:
            for cid in cids:
                for sec in secs:
                    body = urllib.parse.urlencode({
                        "client_id": cid,
                        "client_secret": sec,
                        "refresh_token": sample_refresh_token,
                        "grant_type": "refresh_token",
                    }).encode("utf-8")
                    try:
                        with urllib.request.urlopen(urllib.request.Request("https://oauth2.googleapis.com/token", data=body, method="POST"), timeout=6) as r:
                            res = json.loads(r.read().decode("utf-8"))
                            if res.get("access_token"):
                                _AG_CLIENT_CACHE = (cid, sec)
                                return _AG_CLIENT_CACHE
                    except Exception:
                        pass
        if cids and secs:
            _AG_CLIENT_CACHE = (cids[0], secs[0])
            return _AG_CLIENT_CACHE
    except Exception:
        pass
    return fallback_cid, ""


def _resolve_ag_project_id(access_token: str) -> str:
    if not access_token:
        return "aicode-consumers"
    for base in ("https://cloudcode-pa.googleapis.com", "https://daily-cloudcode-pa.googleapis.com"):
        try:
            req = urllib.request.Request(
                f"{base}/v1internal:loadCodeAssist",
                data=json.dumps({"metadata": {"ideType": "ANTIGRAVITY", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"}}).encode("utf-8"),
                method="POST",
                headers={
                    "Authorization": f"Bearer {access_token}",
                    "Content-Type": "application/json",
                    "User-Agent": "antigravity/1.15.8 darwin/arm64",
                },
            )
            with urllib.request.urlopen(req, timeout=6) as r:
                data = json.loads(r.read().decode("utf-8"))
                proj = data.get("cloudaicompanionProject")
                if proj:
                    return str(proj)
        except Exception:
            pass
    return "aicode-consumers"


def build_oauth_sessions(userdata_dir: Path) -> list[dict[str, Any]]:
    sessions: list[dict[str, Any]] = []
    home_dir = Path.home()

    # 1. Antigravity OAuth tokens (AN / A2 / A3)
    ag_dir = userdata_dir / "providers" / "antigravity"
    ag_files: list[Path] = []
    if ag_dir.exists():
        for p in sorted(ag_dir.rglob("antigravity-oauth-token")):
            if "antigravity-acp" in str(p):
                ag_files.append(p)

    # Order known instances consistently: AN (antigravity), A2 (antigravity_2), A3 (antigravity_3)
    ag_instances = [
        ("AN", "antigravity"),
        ("A2", "antigravity_2"),
        ("A3", "antigravity_3"),
    ]
    sample_refresh = ""
    parsed_ag: list[tuple[str, str, dict[str, Any], dict[str, Any]]] = []
    for idx, p in enumerate(ag_files[:3]):
        badge, inst_id = ag_instances[idx]
        raw = read_json_safe(p, {})
        tok = raw.get("token", {}) if isinstance(raw, dict) else {}
        if isinstance(tok, dict) and (tok.get("access_token") or tok.get("refresh_token")):
            if not sample_refresh and tok.get("refresh_token"):
                sample_refresh = str(tok.get("refresh_token"))
            parsed_ag.append((badge, inst_id, raw, tok))

    ag_cid, ag_sec = _discover_ag_oauth_client(sample_refresh) if parsed_ag else ("", "")
    for badge, inst_id, raw, tok in parsed_ag:
        access_tok = str(tok.get("access_token") or "")
        refresh_tok = str(tok.get("refresh_token") or "")
        proj_id = _resolve_ag_project_id(access_tok) if access_tok else "aicode-consumers"
        sessions.append({
            "providerInstanceId": inst_id,
            "accountBadge": badge,
            "driverKind": "antigravity",
            "email": raw.get("id_token_email") or "",
            "accessToken": access_tok,
            "refreshToken": refresh_tok,
            "expiresAt": str(tok.get("expiry") or ""),
            "accountId": "",
            "projectId": proj_id,
            "tokenEndpoint": "https://oauth2.googleapis.com/token",
            "clientId": str(tok.get("client_id") or ag_cid),
            "clientSecret": str(tok.get("client_secret") or ag_sec),
        })

    # 2. Codex OAuth (~/.codex/auth.json) -> CO / C2
    codex_auth = read_json_safe(home_dir / ".codex" / "auth.json", {})
    if isinstance(codex_auth, dict):
        toks = codex_auth.get("tokens") or {}
        if isinstance(toks, dict) and (toks.get("access_token") or toks.get("refresh_token")):
            acc_id = str(toks.get("account_id") or "")
            if not acc_id and toks.get("id_token"):
                acc_id = _extract_jwt_account_id(str(toks["id_token"]))
            if not acc_id and toks.get("access_token"):
                acc_id = _extract_jwt_account_id(str(toks["access_token"]))
            for badge, inst_id in [("CO", "codex"), ("C2", "codex_2")]:
                sessions.append({
                    "providerInstanceId": inst_id,
                    "accountBadge": badge,
                    "driverKind": "codex",
                    "email": "",
                    "accessToken": toks.get("access_token") or "",
                    "refreshToken": toks.get("refresh_token") or "",
                    "expiresAt": "",
                    "accountId": acc_id,
                    "projectId": "",
                    "tokenEndpoint": "https://auth.openai.com/oauth/token",
                    "clientId": "app_EMoamEEZ73f0CkXaXp7hrann",
                    "clientSecret": "",
                })

    # 3. Claude OAuth (~/.claude/.credentials.json)
    claude_cred = read_json_safe(home_dir / ".claude" / ".credentials.json", {})
    if isinstance(claude_cred, dict):
        co = claude_cred.get("claudeAiOauth") or {}
        if isinstance(co, dict) and (co.get("accessToken") or co.get("refreshToken")):
            sessions.append({
                "providerInstanceId": "claudeAgent",
                "accountBadge": "Claude",
                "driverKind": "claudeAgent",
                "email": "",
                "accessToken": co.get("accessToken") or "",
                "refreshToken": co.get("refreshToken") or "",
                "expiresAt": str(co.get("expiresAt") or ""),
                "accountId": "",
                "projectId": "",
                "tokenEndpoint": "https://console.anthropic.com/v1/oauth/token",
                "clientId": "",
                "clientSecret": "",
            })

    return sessions


def build_accounts(userdata_dir: Path) -> list[dict[str, Any]]:
    settings = read_json_safe(userdata_dir / "settings.json", {})
    providers_dir = userdata_dir / "providers"
    accounts = []
    for tpl in ACCOUNT_TEMPLATES:
        inst = tpl["providerInstanceId"]
        driver = tpl["driverKind"]
        # Active on PC if configured in settings or provider directory exists
        is_active = True
        if isinstance(settings, dict) and "providers" in settings and isinstance(settings["providers"], dict):
            cfg = settings["providers"].get(inst)
            if isinstance(cfg, dict) and cfg.get("enabled") is False:
                is_active = False
        accounts.append({
            **tpl,
            "isActive": is_active,
            "hasLocalSession": (providers_dir / driver).exists() or is_active,
        })
    return accounts


def query_projects_and_threads(userdata_dir: Path) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    db_path = userdata_dir / "statev2.sqlite"
    host_name = socket.gethostname()
    projects: list[dict[str, Any]] = []
    threads: list[dict[str, Any]] = []

    if not db_path.exists():
        return projects, threads

    con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    con.row_factory = sqlite3.Row
    try:
        for row in con.execute(
            "SELECT project_id, title, workspace_root, updated_at, pinned_at FROM projection_projects WHERE deleted_at IS NULL ORDER BY updated_at DESC"
        ):
            projects.append({
                "id": row["project_id"],
                "title": row["title"],
                "workspaceRoot": row["workspace_root"],
                "hostName": host_name,
                "updatedAt": row["updated_at"],
                "isPinned": bool(row["pinned_at"]),
            })

        meta_map: dict[str, dict[str, Any]] = {}
        for row in con.execute(
            "SELECT thread_id, settled_at, pinned_at, model_selection_json FROM projection_threads WHERE deleted_at IS NULL"
        ):
            meta_map[row["thread_id"]] = dict(row)

        for row in con.execute(
            """
            SELECT thread_id, project_id, title, default_provider, provider_instance_id,
                   runtime_mode, interaction_mode, updated_at, created_at, payload_json
            FROM orchestration_v2_projection_threads
            WHERE deleted_at IS NULL AND archived_at IS NULL
            ORDER BY updated_at DESC
            LIMIT 60
            """
        ):
            tid = row["thread_id"]
            meta = meta_map.get(tid, {})
            model_id = "gemini-4-hydrogen"
            thinking = "High"
            try:
                if meta.get("model_selection_json"):
                    ms = json.loads(meta["model_selection_json"])
                    model_id = ms.get("model") or model_id
                    opts = ms.get("options") or {}
                    raw_th = opts.get("thought_level") or opts.get("reasoningEffort") or opts.get("effort")
                    if raw_th:
                        thinking = {"low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra", "max": "Extra"}.get(str(raw_th).lower(), "High")
            except Exception:
                pass

            status = "idle"
            run_row = con.execute(
                "SELECT status FROM orchestration_v2_projection_runs WHERE thread_id = ? ORDER BY ordinal DESC LIMIT 1",
                (tid,),
            ).fetchone()
            if run_row and run_row["status"]:
                status = run_row["status"]

            inst = row["provider_instance_id"] or row["default_provider"] or "antigravity_2"
            threads.append({
                "id": tid,
                "projectId": row["project_id"],
                "title": row["title"] or "Bez tytułu",
                "status": "settled" if meta.get("settled_at") else status,
                "isPinned": bool(meta.get("pinned_at")),
                "isSettled": bool(meta.get("settled_at")),
                "providerInstanceId": inst,
                "accountBadge": badge_for_instance(inst),
                "modelId": model_id,
                "thinkingLevel": thinking,
                "createdAt": row["created_at"],
                "updatedAt": row["updated_at"],
            })
    finally:
        con.close()

    return projects, threads


def query_thread_messages(userdata_dir: Path, thread_id: str) -> list[dict[str, Any]]:
    db_path = userdata_dir / "statev2.sqlite"
    if not db_path.exists():
        return []
    con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    con.row_factory = sqlite3.Row
    msgs: list[dict[str, Any]] = []
    try:
        rows = con.execute(
            """
            SELECT message_id, role, created_at, updated_at, payload_json, search_text
            FROM orchestration_v2_projection_messages
            WHERE thread_id = ?
            ORDER BY created_at ASC
            LIMIT 100
            """,
            (thread_id,),
        ).fetchall()
        for r in rows:
            text = r["search_text"] or ""
            if not text and r["payload_json"]:
                try:
                    pj = json.loads(r["payload_json"])
                    text = pj.get("text") or pj.get("content") or ""
                except Exception:
                    pass
            msgs.append({
                "id": r["message_id"],
                "role": r["role"] or "assistant",
                "content": text,
                "timestamp": r["created_at"],
            })
    finally:
        con.close()
    return msgs


def aggregate_usage(userdata_dir: Path, days: int = 7, provider_filter: str = "all") -> dict[str, Any]:
    cache = read_json_safe(userdata_dir / "usage-summary-cache-v1.json", {})
    entries = cache.get("entries", []) if isinstance(cache, dict) else []

    buckets: list[dict[str, Any]] = []
    for ent in entries:
        b = ent.get("summary", {}).get("buckets", [])
        if b:
            buckets = b
            break

    cutoff = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=max(1, days))).strftime("%Y-%m-%d")

    total_uncached = 0
    total_cached = 0
    total_output = 0
    total_cost = 0.0
    total_savings = 0.0
    total_sessions = 0
    cat_input = 0.0
    cat_cache_read = 0.0
    cat_output = 0.0

    by_provider: dict[str, dict[str, Any]] = {}
    by_day: dict[str, dict[str, Any]] = {}
    by_model: dict[str, dict[str, Any]] = {}

    for b in buckets:
        day = b.get("day", "")
        if day and day < cutoff:
            continue
        prov = b.get("provider", "unknown")
        if provider_filter != "all" and prov.lower() != provider_filter.lower():
            continue

        t = b.get("totals", {})
        uncached = int(t.get("uncachedInputTokens", 0))
        cached = int(t.get("cachedInputTokens", 0))
        output = int(t.get("outputTokens", 0))
        processed = uncached + cached + output
        cost = float(b.get("costUsd", 0.0))
        savings = float(b.get("cacheSavingsUsd", 0.0))
        sessions = int(b.get("sessions", 1))
        cats = b.get("categoryCostUsd", {})

        total_uncached += uncached
        total_cached += cached
        total_output += output
        total_cost += cost
        total_savings += savings
        total_sessions += sessions
        cat_input += float(cats.get("input", 0.0))
        cat_cache_read += float(cats.get("cacheRead", 0.0))
        cat_output += float(cats.get("output", 0.0))

        p_entry = by_provider.setdefault(prov, {"provider": prov, "sessions": 0, "costUsd": 0.0, "tokens": 0})
        p_entry["sessions"] += sessions
        p_entry["costUsd"] += cost
        p_entry["tokens"] += processed

        d_entry = by_day.setdefault(day, {"day": day, "tokens": 0, "costUsd": 0.0, "cachedTokens": 0, "outputTokens": 0})
        d_entry["tokens"] += processed
        d_entry["costUsd"] += cost
        d_entry["cachedTokens"] += cached
        d_entry["outputTokens"] += output

        model_name = b.get("model", "unknown")
        m_key = f"{prov}::{model_name}"
        m_entry = by_model.setdefault(m_key, {"model": model_name, "provider": prov, "costUsd": 0.0, "tokens": 0, "sessions": 0})
        m_entry["costUsd"] += cost
        m_entry["tokens"] += processed
        m_entry["sessions"] += sessions

    processed_total = total_uncached + total_cached + total_output
    provider_rows = sorted(by_provider.values(), key=lambda x: x["costUsd"], reverse=True)
    for row in provider_rows:
        row["sharePercent"] = (row["costUsd"] / total_cost * 100.0) if total_cost > 0 else 0.0

    model_rows = sorted(by_model.values(), key=lambda x: x["costUsd"], reverse=True)
    for idx, row in enumerate(model_rows, 1):
        row["rank"] = idx
        row["sharePercent"] = (row["costUsd"] / total_cost * 100.0) if total_cost > 0 else 0.0

    day_rows = sorted(by_day.values(), key=lambda x: x["day"])

    accounts = build_accounts(userdata_dir)
    limits_rows = [
        {
            "accountBadge": acc["badge"],
            "providerInstanceId": acc["providerInstanceId"],
            "displayName": acc["displayName"],
            "status": "Active" if acc["isActive"] else "Standby",
            "sessionSharePercent": min(100.0, round((processed_total / 500_000_000.0) * 100.0, 1)) if acc["badge"] == "A2" else 12.0,
        }
        for acc in accounts
    ]

    return {
        "environment": socket.gethostname(),
        "days": days,
        "providerFilter": provider_filter,
        "headlineCostUsd": total_cost,
        "headlineTotalTokens": processed_total,
        "sessionCount": total_sessions,
        "providers": provider_rows,
        "dailySeries": day_rows,
        "totals": {
            "processedTokens": processed_total,
            "cachedInputTokens": total_cached,
            "uncachedInputTokens": total_uncached,
            "outputTokens": total_output,
            "cacheSavingsUsd": total_savings,
        },
        "categoryCostUsd": {
            "input": cat_input,
            "cacheRead": cat_cache_read,
            "output": cat_output,
        },
        "breakdownByModel": model_rows,
        "breakdownByDay": [
            {
                "rank": i + 1,
                "model": d["day"],
                "provider": "daily",
                "costUsd": d["costUsd"],
                "sharePercent": (d["costUsd"] / total_cost * 100.0) if total_cost > 0 else 0.0,
                "tokens": d["tokens"],
            }
            for i, d in enumerate(reversed(day_rows))
        ],
        "limits": limits_rows,
    }


def push_usage_snapshot_to_github_gist(userdata_dir: Path, github_pat: str, gist_id: str | None = None) -> str | None:
    """Publishes the latest PC `t3code` usage snapshot to a private GitHub Gist (`t3pad-usage-sync.json`) for off-LAN iPad access."""
    token = (github_pat or "").strip()
    if not token:
        return None
    snapshot = aggregate_usage(userdata_dir, days=30, provider_filter="all")
    bundle = {
        "updatedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "pcHostName": socket.gethostname(),
        "pcSnapshot": snapshot,
    }
    content = json.dumps(bundle, ensure_ascii=False, indent=2)
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "T3Pad-Bridge/2.0",
        "Content-Type": "application/json",
    }
    if not gist_id:
        list_req = urllib.request.Request("https://api.github.com/gists?per_page=50", headers=headers)
        try:
            with urllib.request.urlopen(list_req, timeout=10) as resp:
                for g in json.loads(resp.read().decode("utf-8")):
                    if "t3pad-usage-sync.json" in (g.get("files") or {}):
                        gist_id = g.get("id")
                        break
        except Exception:
            gist_id = None

    if gist_id:
        req = urllib.request.Request(
            f"https://api.github.com/gists/{gist_id}",
            data=json.dumps({"files": {"t3pad-usage-sync.json": {"content": content}}}).encode("utf-8"),
            method="PATCH",
            headers=headers,
        )
    else:
        req = urllib.request.Request(
            "https://api.github.com/gists",
            data=json.dumps({
                "description": "T3Pad Private Usage Sync (PC + iPad Direct)",
                "public": False,
                "files": {"t3pad-usage-sync.json": {"content": content}},
            }).encode("utf-8"),
            method="POST",
            headers=headers,
        )
    with urllib.request.urlopen(req, timeout=12) as resp:
        res_obj = json.loads(resp.read().decode("utf-8"))
        return res_obj.get("id")


def resolve_project_root(userdata_dir: Path, project_id: str) -> Path | None:
    projects, _ = query_projects_and_threads(userdata_dir)
    for p in projects:
        if p["id"] == project_id and p.get("workspaceRoot"):
            return Path(p["workspaceRoot"]).resolve()
    return None


def safe_resolve_path(root: Path, rel_path: str) -> Path:
    cleaned = rel_path.strip().replace("\\", "/").lstrip("/")
    target = (root / cleaned).resolve()
    if target != root and not str(target).startswith(str(root) + os.sep):
        raise PermissionError("Path traversal blocked")
    return target


def _mcp_config(userdata_dir: Path) -> tuple[str, str]:
    auth_data = read_json_safe(userdata_dir / AUTH_FILE_NAME, {})
    endpoint = os.environ.get("T3_ACP_MCP_ENDPOINT") or (auth_data.get("mcpEndpoint") if isinstance(auth_data, dict) else None)
    if not endpoint:
        rt = read_json_safe(userdata_dir / "server-runtime.json", {})
        origin = rt.get("origin") if isinstance(rt, dict) else None
        endpoint = f"{origin.rstrip('/')}/mcp" if origin else "http://127.0.0.1:3773/mcp"
    authorization = os.environ.get("T3_ACP_MCP_AUTHORIZATION") or (auth_data.get("mcpAuthorization") if isinstance(auth_data, dict) else "") or ""
    return endpoint, authorization


def _call_mcp_http(endpoint: str, authorization: str, tool_name: str, args_obj: dict[str, Any]) -> tuple[bool, Any]:
    def post_rpc(payload: dict[str, Any], session_id: str | None = None) -> tuple[str | None, str]:
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
        }
        if authorization:
            headers["Authorization"] = authorization
        if session_id:
            headers["MCP-Session-Id"] = session_id
        req = urllib.request.Request(endpoint, data=json.dumps(payload).encode("utf-8"), method="POST", headers=headers)
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.headers.get("MCP-Session-Id"), resp.read().decode("utf-8", errors="replace")

    sid, _ = post_rpc({
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": {"protocolVersion": "2024-11-05", "capabilities": {}, "clientInfo": {"name": "t3pad-bridge", "version": "2.0.0"}},
    })
    if not sid:
        return False, {"error": "MCP server did not return MCP-Session-Id"}
    post_rpc({"jsonrpc": "2.0", "method": "notifications/initialized"}, session_id=sid)
    _, raw_res = post_rpc({
        "jsonrpc": "2.0",
        "id": 2,
        "method": "tools/call",
        "params": {"name": tool_name, "arguments": args_obj},
    }, session_id=sid)
    parsed = json.loads(raw_res)
    if "error" in parsed:
        return False, {"error": parsed["error"].get("message", str(parsed["error"]))}
    result = parsed.get("result", {})
    content = result.get("content", [])
    if content and isinstance(content, list) and isinstance(content[0], dict) and "text" in content[0]:
        txt = content[0]["text"]
        try:
            data = json.loads(txt)
            return (not result.get("isError", False)), data
        except Exception:
            return (not result.get("isError", False)), {"result": txt}
    return True, result


def invoke_t3_acp_tool(userdata_dir: Path, tool_name: str, args_obj: dict[str, Any]) -> tuple[bool, Any]:
    endpoint, authorization = _mcp_config(userdata_dir)
    if authorization:
        try:
            return _call_mcp_http(endpoint, authorization, tool_name, args_obj)
        except Exception as e:
            http_err = str(e)
    else:
        http_err = "No MCP authorization cached"

    mcp_call = os.environ.get("T3_ACP_MCP_CALL")
    if not mcp_call:
        candidate = userdata_dir / "acp" / "acp-mcp-call.cmd"
        if candidate.exists():
            mcp_call = str(candidate)
    if not mcp_call:
        return False, {"error": f"T3 MCP unavailable ({http_err})"}
    try:
        proc = subprocess.run(
            [mcp_call, tool_name, "-"],
            input=json.dumps(args_obj, ensure_ascii=True),
            text=True,
            capture_output=True,
            timeout=30,
            **NO_WINDOW_KWARGS,
        )
        if proc.returncode != 0:
            return False, {"error": proc.stderr.strip() or proc.stdout.strip() or http_err}
        return True, json.loads(proc.stdout)
    except Exception as e:
        return False, {"error": str(e)}


class BridgeHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


def make_handler(userdata_dir: Path, auth_state: dict[str, str]):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format, *args):
            pass

        def _send_json(self, code: int, obj: Any) -> None:
            body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0:
                return {}
            return json.loads(self.rfile.read(length).decode("utf-8"))

        def _is_authorized(self) -> bool:
            header = self.headers.get("Authorization", "")
            if not header.startswith("Bearer "):
                return False
            supplied = header[7:].strip()
            return hmac.compare_digest(supplied, auth_state["token"])

        def do_GET(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            qs = urllib.parse.parse_qs(parsed.query)

            if path in ("/api/health", "/health"):
                self._send_json(200, {
                    "ok": True,
                    "hostName": socket.gethostname(),
                    "bridgeVersion": "2.0.0",
                })
                return

            if not self._is_authorized():
                self._send_json(401, {"error": "Unauthorized"})
                return

            if path == "/api/bootstrap":
                projects, threads = query_projects_and_threads(userdata_dir)
                self._send_json(200, {
                    "hostName": socket.gethostname(),
                    "accounts": build_accounts(userdata_dir),
                    "oauthSessions": build_oauth_sessions(userdata_dir),
                    "models": build_model_roster(userdata_dir),
                    "projects": projects,
                    "threads": threads,
                })
            elif path == "/api/oauth-sessions":
                self._send_json(200, {"oauthSessions": build_oauth_sessions(userdata_dir)})
            elif path == "/api/threads":
                _, threads = query_projects_and_threads(userdata_dir)
                self._send_json(200, {"threads": threads})
            elif path.startswith("/api/threads/"):
                tid = path.split("/")[3]
                msgs = query_thread_messages(userdata_dir, tid)
                self._send_json(200, {"threadId": tid, "messages": msgs})
            elif path == "/api/usage":
                days = int((qs.get("days") or ["7"])[0])
                prov = (qs.get("provider") or ["all"])[0]
                usage_payload = aggregate_usage(userdata_dir, days=days, provider_filter=prov)
                pat = os.environ.get("T3PAD_GITHUB_PAT", "")
                if pat:
                    try:
                        push_usage_snapshot_to_github_gist(userdata_dir, pat)
                    except Exception:
                        pass
                self._send_json(200, usage_payload)
            elif path.startswith("/api/projects/") and path.endswith("/files"):
                pid = path.split("/")[3]
                rel_dir = (qs.get("path") or [""])[0]
                root = resolve_project_root(userdata_dir, pid)
                if not root or not root.exists():
                    self._send_json(404, {"error": "Project root not found"})
                    return
                try:
                    target_dir = safe_resolve_path(root, rel_dir) if rel_dir else root
                except PermissionError:
                    self._send_json(403, {"error": "Forbidden path"})
                    return
                if not target_dir.is_dir():
                    self._send_json(404, {"error": "Directory not found"})
                    return
                items = []
                for entry in sorted(target_dir.iterdir(), key=lambda x: (not x.is_dir(), x.name.lower()))[:200]:
                    if entry.name.startswith("."):
                        continue
                    rel_child = f"{rel_dir.rstrip('/')}/{entry.name}".lstrip("/") if rel_dir else entry.name
                    items.append({
                        "name": entry.name,
                        "relativePath": rel_child,
                        "isDirectory": entry.is_dir(),
                        "sizeBytes": 0 if entry.is_dir() else entry.stat().st_size,
                    })
                self._send_json(200, {"projectId": pid, "root": str(root), "currentPath": rel_dir, "files": items})
            elif path.startswith("/api/projects/") and path.endswith("/file"):
                pid = path.split("/")[3]
                rel = (qs.get("path") or [""])[0]
                root = resolve_project_root(userdata_dir, pid)
                if not root:
                    self._send_json(404, {"error": "Project not found"})
                    return
                try:
                    target = safe_resolve_path(root, rel)
                    if not target.is_file():
                        self._send_json(404, {"error": "File not found"})
                        return
                    if target.stat().st_size > MAX_TEXT_BYTES:
                        self._send_json(413, {"error": "File exceeds 500 KB RAM guard"})
                        return
                    self._send_json(200, {"path": rel, "content": target.read_text("utf-8", errors="replace")})
                except PermissionError:
                    self._send_json(403, {"error": "Forbidden path"})
            elif path.startswith("/api/projects/") and path.endswith("/diff"):
                pid = path.split("/")[3]
                root = resolve_project_root(userdata_dir, pid)
                if not root or not (root / ".git").exists():
                    self._send_json(200, {"projectId": pid, "diff": "", "changedFiles": []})
                    return
                diff_out = subprocess.check_output(["git", "-C", str(root), "diff"], text=True, stderr=subprocess.DEVNULL, **NO_WINDOW_KWARGS)
                status_out = subprocess.check_output(["git", "-C", str(root), "status", "--porcelain"], text=True, stderr=subprocess.DEVNULL, **NO_WINDOW_KWARGS)
                changed = [l[3:] for l in status_out.splitlines() if len(l) > 3]
                self._send_json(200, {"projectId": pid, "diff": diff_out[:120000], "changedFiles": changed})
            else:
                self._send_json(404, {"error": "Not found"})

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path

            if path == "/api/pair":
                body = self._read_json()
                pin = str(body.get("pin", "")).strip()
                if not pin or not hmac.compare_digest(pin, auth_state["pin"]):
                    self._send_json(403, {"error": "Nieprawidłowy kod parowania (PIN)"})
                    return
                self._send_json(200, {
                    "token": auth_state["token"],
                    "hostName": socket.gethostname(),
                    "bridgeVersion": "2.0.0",
                })
                return

            if not self._is_authorized():
                self._send_json(401, {"error": "Unauthorized"})
                return

            body = self._read_json()
            parts = [p for p in path.split("/") if p]
            if len(parts) == 4 and parts[0] == "api" and parts[1] == "threads":
                tid, action = parts[2], parts[3]
                if action == "send":
                    ok, res = invoke_t3_acp_tool(userdata_dir, "t3_thread_send", {
                        "threadId": tid,
                        "message": body.get("message", ""),
                        "mode": body.get("mode", "auto"),
                    })
                    self._send_json(200 if ok else 502, res)
                    return
                if action == "configure":
                    ok, res = invoke_t3_acp_tool(userdata_dir, "t3_thread_configure", {
                        "threadId": tid,
                        "modelSelection": body.get("modelSelection", {}),
                    })
                    self._send_json(200 if ok else 502, res)
                    return
                if action == "organize":
                    ok, res = invoke_t3_acp_tool(userdata_dir, "t3_thread_organize", {
                        "threadId": tid,
                        "action": body.get("action", "settle"),
                    })
                    self._send_json(200 if ok else 502, res)
                    return

            self._send_json(404, {"error": "Not found"})

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser(description="T3Pad Host Bridge Server")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--userdata", default=str(DEFAULT_USERDATA))
    parser.add_argument("--pin", default=None)
    args = parser.parse_args()

    ud = Path(args.userdata)
    auth = load_or_create_auth(ud, fixed_pin=args.pin)
    server = BridgeHTTPServer((args.host, args.port), make_handler(ud, auth))
    if sys.stdout is not None:
        print(f"T3Pad Bridge listening on http://{args.host}:{args.port} (Host={socket.gethostname()}, Pairing PIN={auth['pin']})")
        sys.stdout.flush()
    server.serve_forever()


if __name__ == "__main__":
    main()
