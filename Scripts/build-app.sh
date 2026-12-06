#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/DeepCodeBridge.app"
BINARY="$ROOT/.build/$CONFIG/DeepCodeBridge"

echo "▸ Building DeepCodeBridge ($CONFIG)"
cd "$ROOT"
swift build -c "$CONFIG"

echo "▸ Assembling app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/DeepCodeBridge"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

echo "▸ Signing ad-hoc"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "✓ $APP"
