#!/bin/bash
# Builds Quote Capture, copies it to ~/Applications and starts it.
# The app is ad-hoc signed, so every rebuild loses Input Monitoring: remove Quote Capture
# from System Settings › Privacy & Security › Input Monitoring with "−" and grant it again.
set -euo pipefail
cd "$(dirname "$0")"

app="build/Quote Capture.app"
rm -rf build
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -O -swift-version 5 -o "$app/Contents/MacOS/QuoteCapture" main.swift
codesign --force --sign - "$app"

if [[ "${1:-}" == "--build-only" ]]; then exit 0; fi

pkill -x QuoteCapture || true
mkdir -p ~/Applications
rm -rf ~/Applications/"Quote Capture.app"
cp -R "$app" ~/Applications/
open ~/Applications/"Quote Capture.app"
