#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 知识库同步偶发产生「 2」幽灵重复源文件（同名类型重复定义会毁掉构建），打包前清理
find GTGo -name "* 2.swift" -delete 2>/dev/null || true
rm -f "appcast 2.json" 2>/dev/null || true

# 4.0 隧道本地默认凭据（文件不入库；缺失时生成空模板，真值由开发者本机维护）
DEFAULTS_FILE="GTGo/Services/Tunnel/TunnelLocalDefaults.swift"
if [ ! -f "$DEFAULTS_FILE" ]; then
  mkdir -p "$(dirname "$DEFAULTS_FILE")"
  cat > "$DEFAULTS_FILE" <<'SWIFTEOF'
import Foundation

enum TunnelLocalDefaults {
    static let server = "https://gtapp.gzrailway.com.cn:7443"
    static let user = ""
    static let password = ""
}
SWIFTEOF
fi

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

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
# 新版 macOS 会给 DerivedData 里的可执行文件附着 com.apple.provenance 等
# 来源追踪属性，codesign 直接拒绝；在暂存副本上清属性并签名可正常通过。
xattr -cr "$STAGE/Payload/GTGo.app"
# 4.0：嵌入自建隧道 SDK（不入库的 Vendor 私有框架）
if [ -d "$ROOT/Vendor/sangfor/SangforSDK.framework" ]; then
  mkdir -p "$STAGE/Payload/GTGo.app/Frameworks"
  cp -R "$ROOT/Vendor/sangfor/SangforSDK.framework" "$STAGE/Payload/GTGo.app/Frameworks/"
  xattr -cr "$STAGE/Payload/GTGo.app/Frameworks/SangforSDK.framework"
  codesign -f -s - "$STAGE/Payload/GTGo.app/Frameworks/SangforSDK.framework"
fi
# Embed entitlements (App Groups) via ad-hoc signature so sideload signers
# preserve/register them; without this the sandbox escape has no group.
codesign -f -s - --entitlements "$ROOT/Config/GTGo.entitlements" "$STAGE/Payload/GTGo.app/GTGo"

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
