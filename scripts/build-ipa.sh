#!/usr/bin/env bash
set -euo pipefail

# Packages the Release app produced by xcodebuild into dist/HermesPanel-unsigned.ipa.
# Usage: ./scripts/build-ipa.sh [derivedDataPath]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${1:-$ROOT/build}"
APP="$BUILD/Build/Products/Release-iphoneos/HermesPanel.app"

if [ ! -d "$APP" ]; then
  echo "找不到 $APP，请先执行 Release 构建（make ipa 会先构建）" >&2
  exit 1
fi

cd "$ROOT"
rm -rf Payload dist
mkdir -p Payload dist
cp -R "$APP" Payload/
zip -qry "dist/HermesPanel-unsigned.ipa" Payload
rm -rf Payload

echo "已生成 dist/HermesPanel-unsigned.ipa"
ls -lh dist/HermesPanel-unsigned.ipa
