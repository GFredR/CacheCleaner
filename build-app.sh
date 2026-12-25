#!/bin/bash
# 用 Xcode 工程（xcodebuild）构建 CacheCleaner.app，输出到包根之外的同级 CacheCleaner-dist/
# 用法: ./build-app.sh
#   - 版本 / Bundle ID / 图标 / 本地化全部由 CacheCleaner.xcodeproj 提供
#   - 产物为 Universal 2（arm64 + x86_64）、ad-hoc 签名、非沙盒
set -e

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST_DIR="${DIST_DIR:-${ROOT_DIR}-dist}"
mkdir -p "$DIST_DIR"

APP_NAME="CacheCleaner"
SCHEME="CacheCleaner"
PROJECT="$ROOT_DIR/CacheCleaner.xcodeproj"
APP_DIR="$DIST_DIR/$APP_NAME.app"
BUILD_LOG="$DIST_DIR/build-app.log"

if [ ! -d "$PROJECT" ]; then
    echo "✗ 找不到 CacheCleaner.xcodeproj（可先执行 xcodegen generate 重新生成）" >&2
    exit 1
fi

# 独立临时 DerivedData：不污染仓库，且每次都是干净构建（发布脚本不接受陈旧产物）
DERIVED_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cachecleaner-xcode.XXXXXX")"
cleanup() { rm -rf "$DERIVED_DIR"; }
trap cleanup EXIT

echo "→ xcodebuild -project CacheCleaner.xcodeproj -scheme CacheCleaner -configuration Release（arm64 + x86_64）"
if ! xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration Release \
    -derivedDataPath "$DERIVED_DIR" \
    -destination 'generic/platform=macOS' \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    build > "$BUILD_LOG" 2>&1; then
    echo "✗ xcodebuild 构建失败，日志末尾：" >&2
    tail -40 "$BUILD_LOG" >&2
    exit 1
fi

BUILT_APP="$DERIVED_DIR/Build/Products/Release/$APP_NAME.app"
if [ ! -d "$BUILT_APP" ]; then
    echo "✗ xcodebuild 成功但找不到产物: $BUILT_APP" >&2
    exit 1
fi

# 替换旧产物（ditto 保留符号链接、签名与扩展属性）
rm -rf "$APP_DIR"
ditto "$BUILT_APP" "$APP_DIR"

# 硬校验：本地化资源 / 内嵌框架 / Universal 架构 / 版本号，任一缺失直接失败，不交付半成品
for loc in zh-Hans en; do
    if [ ! -d "$APP_DIR/Contents/Resources/${loc}.lproj" ]; then
        echo "✗ 产物缺失 ${loc}.lproj 本地化资源，拒绝交付" >&2
        exit 1
    fi
done
if [ ! -d "$APP_DIR/Contents/Frameworks/CacheCleanerCore.framework" ]; then
    echo "✗ 产物缺失内嵌框架 CacheCleanerCore.framework" >&2
    exit 1
fi

ARCHS_FOUND="$(lipo -archs "$APP_DIR/Contents/MacOS/$APP_NAME")"
HAVE_ARM64=0
HAVE_X86_64=0
case " $ARCHS_FOUND " in *" arm64 "*) HAVE_ARM64=1 ;; esac
case " $ARCHS_FOUND " in *" x86_64 "*) HAVE_X86_64=1 ;; esac
if [ "$HAVE_ARM64" -ne 1 ] || [ "$HAVE_X86_64" -ne 1 ]; then
    echo "✗ 产物不是 Universal 2（arm64 + x86_64），实际架构: $ARCHS_FOUND" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print:CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
if [ -z "$VERSION" ]; then
    echo "✗ 读取产物版本号失败" >&2
    exit 1
fi

# 与 project.yml 的 MARKETING_VERSION 比对：防止「工程里升了版、发布脚本产出的还是旧版」错位
EXPECTED_VERSION="$(sed -n 's/^.*MARKETING_VERSION: "\([^"]*\)".*/\1/p' "$ROOT_DIR/project.yml" | head -1)"
if [ -z "$EXPECTED_VERSION" ]; then
    echo "✗ 无法从 project.yml 读取 MARKETING_VERSION" >&2
    exit 1
fi
if [ "$VERSION" != "$EXPECTED_VERSION" ]; then
    echo "✗ 版本不一致：产物 $VERSION ≠ project.yml MARKETING_VERSION $EXPECTED_VERSION" >&2
    exit 1
fi

rm -f "$BUILD_LOG"

echo ""
echo "✓ 生成 $APP_DIR"
echo "  版本: $VERSION · 架构: $ARCHS_FOUND"
echo "  → open $APP_DIR                # 启动"
echo "  → ./make-dmg.sh                # 打 DMG 安装包"
echo "  → swift verify-app-bundle.swift $APP_DIR   # 验证产物 i18n"
