#!/usr/bin/env python3
"""CMF Map's AltStore source: the JSON AltStore reads to show CMF Map and offer each new build as an update.

The Build workflow runs this after each push to main, attaches the IPA and this source.json to a release
(build-<run>), and AltStore finds the newest one at
  https://github.com/<owner>/<repo>/releases/latest/download/source.json
Add that URL once in AltStore (Sources, +); from then on a new build shows as an update in My Apps.

  python3 ios/altsource.py --ipa ios/dist/CMFMap.ipa --repo asmrayat/CMFR --tag build-12 \
      --version 1.0.12 --build 12 --notes "What changed" -o source.json
"""
import argparse, datetime, hashlib, json, os, pathlib


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ipa", required=True)
    ap.add_argument("--repo", required=True)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--version", required=True)
    ap.add_argument("--build", required=True)
    ap.add_argument("--notes", default="")
    ap.add_argument("-o", "--out", required=True)
    a = ap.parse_args()

    ipa = pathlib.Path(a.ipa)
    data = ipa.read_bytes()
    raw = f"https://raw.githubusercontent.com/{a.repo}/main"
    source = {
        "name": "CMF Map",
        "identifier": f"io.github.{a.repo.split('/')[0].lower()}.cmfmap",
        "subtitle": "Your own builds of CMF Map",
        "description": "CMF Map for the CMF Watch Pro 2, built by GitHub Actions from "
                       f"github.com/{a.repo}. Each push to main shows up here as an update.",
        "iconURL": f"{raw}/ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
        "website": f"https://github.com/{a.repo}",
        "tintColor": "#30D158",
        "apps": [{
            "name": "CMF Map",
            "bundleIdentifier": "app.cmfmap.ios",
            "developerName": a.repo.split("/")[0],
            "subtitle": "Maps, Navigation and Transit on the watch",
            "localizedDescription": "Maps, Navigation, Offline Maps and Transit for the CMF Watch Pro 2.",
            "iconURL": f"{raw}/ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
            "tintColor": "#30D158",
            "category": "utilities",
            "versions": [{
                "version": a.version,
                "buildVersion": a.build,
                "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "localizedDescription": a.notes or f"Build {a.build}",
                "downloadURL": f"https://github.com/{a.repo}/releases/download/{a.tag}/{ipa.name}",
                "size": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
                "minOSVersion": "17.0",
            }],
            "appPermissions": {
                "entitlements": [],
                "privacy": {
                    "NSBluetoothAlwaysUsageDescription": "Talks to your CMF Watch.",
                    "NSLocationAlwaysAndWhenInUseUsageDescription": "Maps, routes and trips work with the phone in your pocket.",
                },
            },
        }],
        "news": [],
    }
    pathlib.Path(a.out).write_text(json.dumps(source, indent=2) + "\n")
    print(f"{a.out}: CMF Map {a.version} ({a.build}), {len(data)} bytes")


if __name__ == "__main__":
    main()
