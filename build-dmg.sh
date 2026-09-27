#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGURATION="${OPEN_SOLID_CONFIGURATION:-Release}"
CACHE_ROOT="${OPEN_SOLID_CACHE_DIR:-$(cd "$ROOT_DIR/.." && pwd)/.openSolid-cache}"
DERIVED_DATA_DIR="${OPEN_SOLID_DERIVED_DATA_DIR:-$CACHE_ROOT/DerivedData}"
GEOMETRY_BUILD_DIR="${OPEN_SOLID_GEOMETRY_BUILD_DIR:-$CACHE_ROOT/OCCT/7.9.3}"
OUTPUT_PATH="${OPEN_SOLID_DMG_PATH:-}"

usage() {
    cat <<'USAGE'
用法：./build-dmg.sh [--configuration Debug|Release] [--output PATH]

构建 macOS arm64 应用、OCCT 7.9.3 几何内核，并生成包含 openSolid.app 与
/Applications 快捷方式的拖拽安装 DMG。

选项：
  -c, --configuration  Xcode 配置，默认 Release
  -o, --output         DMG 输出路径，默认 dist/openSolid-<版本>-macos-arm64.dmg
  -h, --help           显示此帮助

缓存默认放在项目旁边的 .openSolid-cache（本项目位于外置盘时，缓存也位于外置盘）。
也可通过 OPEN_SOLID_CACHE_DIR、OPEN_SOLID_DERIVED_DATA_DIR、
OPEN_SOLID_GEOMETRY_BUILD_DIR、OPEN_SOLID_DMG_PATH 环境变量指定目录或输出路径。
USAGE
}

while (($#)); do
    case "$1" in
        -c|--configuration)
            [[ $# -ge 2 ]] || { echo "缺少 --configuration 的值。" >&2; exit 2; }
            CONFIGURATION="$2"
            shift 2
            ;;
        -o|--output)
            [[ $# -ge 2 ]] || { echo "缺少 --output 的值。" >&2; exit 2; }
            OUTPUT_PATH="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "未知参数：$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$CONFIGURATION" != "Debug" && "$CONFIGURATION" != "Release" ]]; then
    echo "配置只支持 Debug 或 Release：$CONFIGURATION" >&2
    exit 2
fi

if [[ "$(uname -m)" != "arm64" ]]; then
    echo "当前 OCCT 构建配置只支持 macOS arm64。" >&2
    exit 2
fi

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    for candidate in \
        "/Volumes/Software2/Xcode.app/Contents/Developer" \
        "/Applications/Xcode.app/Contents/Developer"; do
        if [[ -x "$candidate/usr/bin/xcodebuild" ]]; then
            DEVELOPER_DIR="$candidate"
            break
        fi
    done
fi
if [[ -z "${DEVELOPER_DIR:-}" || ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
    echo "找不到完整 Xcode。请安装 Xcode，或设置 DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer。" >&2
    exit 2
fi
export DEVELOPER_DIR
export OPEN_SOLID_CACHE_DIR="$CACHE_ROOT"

mkdir -p "$CACHE_ROOT/Components/MetalToolchain" "$CACHE_ROOT/MetalCheck"

ensure_metal_toolchain() {
    local component_dir="$CACHE_ROOT/Components/MetalToolchain"
    local component_image=""
    local toolchain_info=""
    local toolchain_id=""
    local mounted_info=""
    local mounted_toolchain=""
    local cached_toolchain="$CACHE_ROOT/Toolchains/Metal.xctoolchain"
    local user_toolchains="$HOME/Library/Developer/Toolchains"
    local -a toolchain_args=()
    XCODEBUILD_TOOLCHAIN_ARGS=()
    local air_file="$CACHE_ROOT/MetalCheck/ViewportShaders.air"
    local metallib_file="$CACHE_ROOT/MetalCheck/ViewportShaders.metallib"

    for toolchain_info in "$user_toolchains"/*/ToolchainInfo.plist \
        "/Library/Developer/Toolchains"/*/ToolchainInfo.plist; do
        [[ -f "$toolchain_info" ]] || continue
        toolchain_id="$(/usr/libexec/PlistBuddy -c 'Print :Identifier' "$toolchain_info" 2>/dev/null || true)"
        if [[ "$toolchain_id" == com.apple.dt.toolchain.Metal.* ]]; then
            break
        fi
        toolchain_id=""
    done

    if [[ -z "$toolchain_id" ]] && ! xcrun --sdk macosx metal -v >/dev/null 2>&1; then
        echo "Metal Toolchain 尚未安装到所选 Xcode，正在通过 xcodebuild 下载官方组件……"
        xcodebuild -downloadComponent MetalToolchain -exportPath "$component_dir"
        component_image="$(find "$component_dir" -maxdepth 2 \( -iname '*.exportedBundle' -o -iname '*metaltoolchain*.dmg' \) -print -quit)"
        if [[ -z "$component_image" ]]; then
            echo "Xcode 下载完成，但在 $component_dir 中找不到可导入的 Metal Toolchain 组件。" >&2
            echo "请检查 Xcode 组件下载状态后重试。" >&2
            exit 2
        fi
        echo "正在将 Metal Toolchain 注册到 Xcode……"
        if ! xcodebuild -importComponent MetalToolchain -importPath "$component_image"; then
            echo "Xcode 未能注册下载的组件，将检查系统已挂载的 Metal Toolchain。" >&2
        fi
        for toolchain_info in "$user_toolchains"/*/ToolchainInfo.plist \
            "/Library/Developer/Toolchains"/*/ToolchainInfo.plist; do
            [[ -f "$toolchain_info" ]] || continue
            toolchain_id="$(/usr/libexec/PlistBuddy -c 'Print :Identifier' "$toolchain_info" 2>/dev/null || true)"
            [[ "$toolchain_id" == com.apple.dt.toolchain.Metal.* ]] && break
            toolchain_id=""
        done
    fi

    if [[ -z "$toolchain_id" ]] && ! xcrun --sdk macosx metal -v >/dev/null 2>&1; then
        mounted_info="$(find /var/run/com.apple.security.cryptexd/mnt -maxdepth 6 -path '*/Metal.xctoolchain/ToolchainInfo.plist' -print -quit 2>/dev/null || true)"
        if [[ -n "$mounted_info" ]]; then
            mounted_toolchain="$(dirname "$mounted_info")"
            mkdir -p "$(dirname "$cached_toolchain")" "$user_toolchains"
            if [[ ! -x "$cached_toolchain/usr/bin/metal" ]]; then
                echo "正在把系统挂载的 Metal Toolchain 缓存到外置盘……"
                rm -rf "$cached_toolchain"
                ditto "$mounted_toolchain" "$cached_toolchain"
            fi
            if [[ ! -L "$user_toolchains/Metal.xctoolchain" ]]; then
                if [[ -e "$user_toolchains/Metal.xctoolchain" ]]; then
                    echo "用户工具链路径已存在且不是 openSolid 缓存链接：$user_toolchains/Metal.xctoolchain" >&2
                    exit 2
                fi
                ln -s "$cached_toolchain" "$user_toolchains/Metal.xctoolchain"
            fi
            toolchain_info="$user_toolchains/Metal.xctoolchain/ToolchainInfo.plist"
            toolchain_id="$(/usr/libexec/PlistBuddy -c 'Print :Identifier' "$toolchain_info")"
        fi
    fi

    if [[ -n "$toolchain_id" ]]; then
        toolchain_args=(--toolchain "$toolchain_id" --sdk macosx)
        XCODEBUILD_TOOLCHAIN_ARGS=(-toolchain "$toolchain_id")
    elif xcrun --sdk macosx metal -v >/dev/null 2>&1; then
        toolchain_args=(--sdk macosx)
    else
        echo "找不到可由 Xcode 使用的 Metal Toolchain。请在 Xcode > Settings > Components 安装 Metal Toolchain，然后重试。" >&2
        exit 2
    fi
    if ! xcrun "${toolchain_args[@]}" metal -v >/dev/null 2>&1; then
        echo "Metal 编译器无法通过当前 Xcode 工具链启动。" >&2
        exit 2
    fi
    if ! xcrun "${toolchain_args[@]}" metallib -version >/dev/null 2>&1; then
        echo "Metal 编译器已找到，但 metallib 工具不可用；请修复 Xcode Metal Toolchain 安装。" >&2
        exit 2
    fi

    echo "正在预编译 Metal 视口着色器……"
    xcrun "${toolchain_args[@]}" metal -c "$ROOT_DIR/openSolid/ViewportShaders.metal" -o "$air_file"
    xcrun "${toolchain_args[@]}" metallib "$air_file" -o "$metallib_file"
    echo "Metal Toolchain 检查通过：$metallib_file"
}

ensure_metal_toolchain

for tool in cmake curl tar shasum xcodebuild codesign ditto hdiutil; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        if [[ "$tool" == "cmake" ]]; then
            echo "缺少 CMake 3.20+。可通过 Homebrew 安装：brew install cmake" >&2
        else
            echo "缺少必需工具：$tool" >&2
        fi
        exit 2
    fi
done

if [[ "$CONFIGURATION" == "Release" ]]; then
    BUILD_SUFFIX=""
else
    BUILD_SUFFIX="-Debug"
fi

xcodebuild \
    -project "$ROOT_DIR/openSolid.xcodeproj" \
    -scheme openSolid \
    -configuration "$CONFIGURATION" \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    "${XCODEBUILD_TOOLCHAIN_ARGS[@]}" \
    CODE_SIGNING_ALLOWED=NO \
    build

APP_PATH="$DERIVED_DATA_DIR/Build/Products/$CONFIGURATION/openSolid.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "Xcode 构建结束，但没有找到应用：$APP_PATH" >&2
    exit 1
fi

export OPEN_SOLID_GEOMETRY_BUILD_DIR="$GEOMETRY_BUILD_DIR"
"$ROOT_DIR/openSolid/Geometry/build-kernel.sh" "$APP_PATH"

# 给完整 app bundle 做本地 ad-hoc 签名，确保内嵌 dylib 与资源在打包后通过签名一致性检查。
# 这不是 Developer ID 签名或公证，不能替代正式发布签名流程。
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
if [[ -z "$OUTPUT_PATH" ]]; then
    OUTPUT_PATH="$ROOT_DIR/dist/openSolid-${APP_VERSION}-macos-arm64${BUILD_SUFFIX}.dmg"
fi
if [[ "$OUTPUT_PATH" != /* ]]; then
    OUTPUT_PATH="$ROOT_DIR/$OUTPUT_PATH"
fi
if [[ "$OUTPUT_PATH" != *.dmg ]]; then
    echo "输出文件必须使用 .dmg 扩展名：$OUTPUT_PATH" >&2
    exit 2
fi
OUTPUT_DIR="$(dirname "$OUTPUT_PATH")"
mkdir -p "$OUTPUT_DIR"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/openSolid-dmg.XXXXXX")"
TEMP_DMG="${OUTPUT_PATH%.dmg}.tmp-$$.dmg"
cleanup() {
    rm -rf "$STAGING_DIR"
    rm -f "$TEMP_DMG"
}
trap cleanup EXIT

ditto "$APP_PATH" "$STAGING_DIR/openSolid.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$TEMP_DMG"
hdiutil create \
    -ov \
    -volname "openSolid ${APP_VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$TEMP_DMG"

mv -f "$TEMP_DMG" "$OUTPUT_PATH"
echo
echo "构建完成：$APP_PATH"
echo "DMG 文件：$OUTPUT_PATH"
echo "注意：此 DMG 使用 ad-hoc 签名，供本地测试；正式分发需要 Developer ID 签名与公证。"
