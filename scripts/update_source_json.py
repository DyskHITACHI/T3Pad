#!/usr/bin/env python3
"""Generate or update AltStore / SideStore OTA source.json from CI release metadata."""

from __future__ import annotations

import argparse
import datetime
import json
import subprocess
from pathlib import Path


def collect_git_notes(notes_file: Path | None) -> str:
    if notes_file and notes_file.exists():
        text = notes_file.read_text("utf-8").strip()
        if text:
            return text
    try:
        out = subprocess.check_output(
            [
                "git", "log", "-n", "5",
                "--grep=[skip ci]", "--invert-grep",
                "--pretty=format:• %s (%h)",
            ],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        if out:
            return out
    except Exception:
        pass
    return "Aktualizacja T3Pad (arm64, iPadOS 26/27)."


def update_source_json(
    source_path: Path,
    repo: str,
    branch: str,
    run_number: int,
    ipa_path: Path,
    version_description: str | None = None,
) -> dict:
    version = f"1.0.{run_number}"
    build_version = str(run_number)
    tag = f"v{version}"
    now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    ipa_size = ipa_path.stat().st_size if ipa_path.exists() else 0

    icon_url = f"https://raw.githubusercontent.com/{repo}/{branch}/T3Pad/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
    download_url = f"https://github.com/{repo}/releases/download/{tag}/T3Pad-unsigned.ipa"
    website_url = f"https://github.com/{repo}"

    notes = (version_description or "").strip() or (
        f"Kompilacja T3Pad {tag} (build {build_version}) dla iPadOS 26/27 (arm64). "
        "Multi-provider AI z auto-sync modeli, auto-failover 429/503, BGContinuedProcessingTask i podgląd esbuild-wasm."
    )

    existing_versions: list[dict] = []
    if source_path.exists():
        try:
            old_data = json.loads(source_path.read_text("utf-8"))
            apps = old_data.get("apps", [])
            if apps and isinstance(apps[0], dict):
                existing_versions = [
                    v for v in apps[0].get("versions", [])
                    if isinstance(v, dict) and v.get("buildVersion") != build_version
                ]
        except Exception:
            existing_versions = []

    new_version_entry = {
        "version": version,
        "buildVersion": build_version,
        "date": now_iso,
        "downloadURL": download_url,
        "size": ipa_size,
        "minOSVersion": "26.0",
        "versionDescription": notes,
        "localizedDescription": notes,
    }

    versions = [new_version_entry] + existing_versions[:9]

    source_doc = {
        "name": "T3Pad OTA Source",
        "subtitle": "Natywne wydania T3Pad dla iPadOS 26/27 (SideStore / AltStore)",
        "description": "Oficjalne źródło OTA dla T3Pad — lokalnego środowiska AI T3 Code na iPad 11 (A16).",
        "iconURL": icon_url,
        "website": website_url,
        "tintColor": "#3B7DF5",
        "apps": [
            {
                "name": "T3Pad",
                "bundleIdentifier": "com.t3pad.app",
                "developerName": repo.split("/")[0] if "/" in repo else "T3Pad",
                "subtitle": "Lokalny workspace AI T3 Code na iPadOS 27",
                "localizedDescription": (
                    "Lokalne środowisko deweloperskie AI dla iPada (A16, 6 GB RAM): edytor kodu i pliki w aplikacji Pliki, "
                    "wielodostawcowy agent BYOK z automatyczną synchronizacją modeli i failover 429/503, "
                    "prawdziwe wykonanie w tle BGContinuedProcessingTask, podgląd Live esbuild-wasm, "
                    "przypięte zakładki Gemini/ChatGPT/Codespaces, GitHub REST/GraphQL oraz montaż MP4 AVFoundation."
                ),
                "iconURL": icon_url,
                "tintColor": "#3B7DF5",
                "category": "developer",
                "version": version,
                "versionDate": now_iso,
                "versionDescription": notes,
                "downloadURL": download_url,
                "size": ipa_size,
                "versions": versions,
            }
        ],
        "news": [],
    }

    source_path.write_text(json.dumps(source_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return source_doc


def main() -> None:
    parser = argparse.ArgumentParser(description="Update AltStore/SideStore source.json")
    parser.add_argument("--source", default="source.json")
    parser.add_argument("--repo", required=True, help="owner/repo")
    parser.add_argument("--branch", default="main")
    parser.add_argument("--run-number", type=int, required=True)
    parser.add_argument("--ipa", default="T3Pad-unsigned.ipa")
    parser.add_argument("--notes-file", default="")
    args = parser.parse_args()

    notes_path = Path(args.notes_file) if args.notes_file else None
    notes = collect_git_notes(notes_path)

    doc = update_source_json(
        source_path=Path(args.source),
        repo=args.repo,
        branch=args.branch,
        run_number=args.run_number,
        ipa_path=Path(args.ipa),
        version_description=notes,
    )
    print(f"Updated {args.source}: version={doc['apps'][0]['versions'][0]['version']} size={doc['apps'][0]['size']}")


if __name__ == "__main__":
    main()
