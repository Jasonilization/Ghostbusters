#!/bin/bash
# Build Ghostbusters.app and install it to ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

echo "==> Compiling Ghostbusters"
rm -rf Ghostbusters.app GhostClean.app
mkdir -p Ghostbusters.app/Contents/MacOS
swiftc -O -swift-version 5 \
    -o Ghostbusters.app/Contents/MacOS/Ghostbusters \
    Sources/main.swift
cp Info.plist Ghostbusters.app/Contents/Info.plist
codesign --force --sign - Ghostbusters.app

echo "==> Installing to ~/Applications"
mkdir -p "$HOME/Applications"
pkill -x Ghostbusters 2>/dev/null || true
pkill -x GhostClean 2>/dev/null || true      # pre-rename installs
sleep 0.5
rm -rf "$HOME/Applications/Ghostbusters.app"
rm -rf "$HOME/Applications/GhostClean.app"   # pre-rename installs
cp -R Ghostbusters.app "$HOME/Applications/"

open "$HOME/Applications/Ghostbusters.app"
echo "==> Done — Ghostbusters is running (ghost icon in your menu bar)."
