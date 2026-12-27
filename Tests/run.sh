#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/nodebar-tests.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -target arm64-apple-macos13.0 \
  Sources/{Config,Experiment,GPU,LinkMonitor,Notifier,RustDesk,Shell,Tailscale}.swift \
  Tests/main.swift -o "$work/NodeBarTests"
HOME="$work" CFFIXED_USER_HOME="$work" "$work/NodeBarTests"
