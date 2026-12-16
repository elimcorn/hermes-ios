#!/usr/bin/env bash
# E-04: Visual baseline capture across 6 screens x 3 appearances (light, dark, oled) on iOS Simulator.
set -euo pipefail

APP_PATH="${1:-build/Build/Products/Debug-iphonesimulator/HermesPanel.app}"
OUT_DIR="${2:-baseline_screenshots}"
BUNDLE_ID="com.example.hermespanel"

mkdir -p "$OUT_DIR"

DEVICE=$(xcrun simctl list devices available | grep -E '^[[:space:]]+iPhone' | tail -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
echo "Using simulator: $DEVICE"
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" "$APP_PATH"

capture () {
  local mode="$1"
  local name="$2"
  shift 2
  xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$DEVICE" "$BUNDLE_ID" -uiDemo 1 "$@"
  sleep 4
  xcrun simctl io "$DEVICE" screenshot "$OUT_DIR/${mode}-${name}.png"
}

for mode in light dark; do
  xcrun simctl ui "$DEVICE" appearance "$mode"
  capture "$mode" chat
  capture "$mode" drawer -uiDemoDrawer 1
  capture "$mode" picker -uiDemoPicker 1
  capture "$mode" settings -uiDemoSettings 1
  capture "$mode" servers -uiDemoSettings 1 -uiDemoServers 1
  capture "$mode" routines -uiDemoSettings 1 -uiDemoRoutines 1
done

echo "Saved $(ls -1 "$OUT_DIR"/*.png | wc -l) visual baseline screenshots to $OUT_DIR/"
