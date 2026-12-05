#!/usr/bin/env python3
"""Query OSV for advisories affecting every package in pubspec.lock.

Usage (from the repo root):
    python3 tool/audit_dependencies.py

Exit code 1 when at least one advisory is found, so CI can gate on it.
Uses only the Python standard library.
"""
import json
import re
import sys
import urllib.request

LOCK = "pubspec.lock"
OSV_BATCH = "https://api.osv.dev/v1/querybatch"


def locked_packages():
    packages = []
    current = None
    with open(LOCK, encoding="utf-8") as fh:
        for line in fh:
            m = re.match(r"^  ([A-Za-z0-9_]+):\s*$", line)
            if m:
                current = m.group(1)
                continue
            m = re.match(r'^    version: "([^"]+)"', line)
            if m and current:
                packages.append((current, m.group(1)))
                current = None
    return packages


def main():
    packages = locked_packages()
    queries = [
        {"package": {"name": name, "ecosystem": "Pub"}, "version": version}
        for name, version in packages
    ]
    req = urllib.request.Request(
        OSV_BATCH,
        data=json.dumps({"queries": queries}).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        results = json.load(resp).get("results", [])

    hits = 0
    for (name, version), result in zip(packages, results):
        for vuln in result.get("vulns", []):
            hits += 1
            print(f"ADVISORY {vuln.get('id')}: {name} {version}")
            summary = vuln.get("summary")
            if summary:
                print(f"  {summary}")
    print(f"Checked {len(packages)} locked packages; {hits} advisory hit(s).")
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main())
