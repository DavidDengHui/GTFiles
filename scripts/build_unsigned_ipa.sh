#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PROJECT="GTGo.xcodeproj"
SCHEME="GTGo"
CONFIG="Release"

SETTINGS="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null)"
VERSION="$(echo "$SETTINGS" | awk '/^[[:space:]]*MARKETING_VERSION = /{print $3; exit}')"
BUILD="$(echo "$SETTINGS" | awk '/^[[:space:]]*CURRENT_PROJECT_VERSION = /{print $3; exit}')"
if [ -z "$VERSION" ] || [ -z "$BUILD" ]; then
  echo "无法读取版本号" >&2
  exit 1
fi

# 命名规则：GTGo-标记-版本号-构建号.ipa（标记 beta / release）
case "$VERSION" in
  *-beta.*) MARKER="beta"; BASE="${VERSION%-beta.*}" ;;
  *) MARKER="release"; BASE="$VERSION" ;;
esac

OUT="build/GTGo-${MARKER}-${BASE}-${BUILD}.ipa"
DERIVED="build/DerivedData"

rm -rf "$DERIVED"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
  -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build >/dev/null

APP="$DERIVED/Build/Products/${CONFIG}-iphoneos/GTGo.app"
if [ ! -d "$APP" ]; then
  echo "构建失败：未找到产物" >&2
  exit 1
fi

xattr -cr "$APP"
# Embed entitlements (App Groups) via ad-hoc signature so sideload signers
# preserve/register them; without this the sandbox escape has no group.
codesign -f -s - --entitlements "$ROOT/Config/GTGo.entitlements" "$APP/GTGo"
STAGE="$(mktemp -d)"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"

mkdir -p build
rm -f "$OUT"
(
  cd "$STAGE"
  COPYFILE_DISABLE=1 /usr/bin/zip -qry -X "$ROOT/$OUT" Payload
)
rm -rf "$STAGE"

unzip -t "$OUT" >/dev/null
echo "$OUT"
shasum -a 256 "$OUT"
