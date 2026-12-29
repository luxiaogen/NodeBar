#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/nodebar-tests.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
sources=()
for source in Sources/*.swift; do
    [[ "$source" == Sources/main.swift ]] || sources+=("$source")
done
cp -R Resources/en.lproj "$work/"
swiftc -swift-version 5 -target arm64-apple-macos13.0 \
  "${sources[@]}" \
  Tests/main.swift -o "$work/NodeBarTests"
HOME="$work" CFFIXED_USER_HOME="$work" "$work/NodeBarTests"
python3 Tests/launcher.py
