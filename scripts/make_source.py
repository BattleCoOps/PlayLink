#!/usr/bin/env python3
"""Writes an AltStore/SideStore source (source.json) for the latest PlayLink build."""
import json
import os
import sys
from datetime import datetime, timezone

ipa_path, version, build, notes, out_path = sys.argv[1:6]
repo = os.environ.get("GITHUB_REPOSITORY", "BattleCoOps/PlayLink")
# Each version's IPA lives in its own release (v1.0.0, v1.0.1, ...).
download_url = f"https://github.com/{repo}/releases/download/v{version}/PlayLink.ipa"
source_url = f"https://github.com/{repo}/releases/latest/download/source.json"

source = {
    "name": "PlayLink",
    "identifier": "com.battlecoops.playlink.source",
    "sourceURL": source_url,
    "subtitle": "Personal builds of PlayLink",
    "description": "Automatic builds of PlayLink from GitHub.",
    "iconURL": f"https://raw.githubusercontent.com/{repo}/main/Resources/AppIcon.png",
    "tintColor": "#3FD8FF",
    "apps": [
        {
            "name": "PlayLink",
            "bundleIdentifier": "com.battlecoops.PlayLink",
            "developerName": "BattleCoOps",
            "subtitle": "Remote Play with frame generation and upscaling",
            "localizedDescription": "A personal Remote Play client for PS5 and PS4, with frame generation and upscaling.",
            "iconURL": f"https://raw.githubusercontent.com/{repo}/main/Resources/AppIcon.png",
            "tintColor": "#3FD8FF",
            "category": "entertainment",
            # Older/other clients read these top-level fields instead of "versions"
            "version": version,
            "versionDate": datetime.now(timezone.utc).strftime("%Y-%m-%d"),
            "versionDescription": notes,
            "downloadURL": download_url,
            "size": os.path.getsize(ipa_path),
            "versions": [
                {
                    "version": version,
                    "buildVersion": build,
                    "buildNumber": build,
                    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "localizedDescription": notes,
                    "downloadURL": download_url,
                    "size": os.path.getsize(ipa_path),
                    "minOSVersion": "26.0",
                }
            ],
            "appPermissions": {
                "entitlements": [],
                "privacy": {
                    "NSLocalNetworkUsageDescription": "PlayLink connects to your PlayStation on your home network for Remote Play."
                },
            },
        }
    ],
    "news": [],
}

with open(out_path, "w") as f:
    json.dump(source, f, indent=2)
print(f"Wrote {out_path} for {version} ({build})")
