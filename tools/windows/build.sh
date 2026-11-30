#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.local/bin:$PATH"
ROOT=$(git rev-parse --show-toplevel)
MODE=
OUTPUT=
NOITA_DIR=
RELEASE=0

while (($#)); do
    case "$1" in
        --mode)
            (($# >= 2)) || { echo "--mode requires public or game" >&2; exit 2; }
            MODE=$2
            shift 2
            ;;
        --output)
            (($# >= 2)) || { echo "--output requires a directory" >&2; exit 2; }
            OUTPUT=$2
            shift 2
            ;;
        --noita-dir)
            (($# >= 2)) || { echo "--noita-dir requires a directory" >&2; exit 2; }
            NOITA_DIR=$2
            shift 2
            ;;
        --release)
            RELEASE=1
            shift
            ;;
        *)
            echo "unknown build option: $1" >&2
            exit 2
            ;;
    esac
done

[[ "$MODE" == public || "$MODE" == game ]] || { echo "--mode must be public or game" >&2; exit 2; }
[[ -n "$OUTPUT" ]] || { echo "--output is required" >&2; exit 2; }
[[ "$MODE" != game || -n "$NOITA_DIR" ]] || { echo "game mode requires --noita-dir" >&2; exit 2; }
[[ "$MODE" != game || "$RELEASE" == 0 ]] || { echo "--release is only supported for public APKs" >&2; exit 2; }

mkdir -p "$OUTPUT"
LOG="$OUTPUT/noitadroid-${MODE}-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$LOG") 2>&1

fail() {
    echo "ERROR: $*" >&2
    echo "Build log: $LOG" >&2
    exit 1
}
on_error() {
    status=$?
    echo "ERROR: command failed at build.sh:$1 (exit $status)" >&2
    echo "Build log: $LOG" >&2
    exit "$status"
}
trap 'on_error "$LINENO"' ERR

echo "NoitaDroid Windows/WSL build"
echo "Repository: $ROOT"
echo "Mode: $MODE"
echo "Output directory: $OUTPUT"
echo "Started: $(date -u +%FT%TZ)"

for tool in git uv java cmake ninja make rsync clang; do
    command -v "$tool" >/dev/null 2>&1 || fail "required command '$tool' is missing; run tools/windows/setup.ps1"
done
java -version 2>&1 | head -3
uv --version

if [[ ! -f "$ROOT/third_party/luajit/src/lua.h" ]]; then
    echo "Initializing the LuaJIT submodule..."
    git -C "$ROOT" submodule update --init third_party/luajit
fi
[[ -f "$ROOT/third_party/luajit/src/lua.h" ]] || fail "LuaJIT submodule is unavailable"

if [[ -z "${ANDROID_HOME:-}" ]]; then
    if [[ -n "${ANDROID_SDK_ROOT:-}" ]]; then
        ANDROID_HOME=$ANDROID_SDK_ROOT
    elif [[ -f "$ROOT/android/local.properties" ]]; then
        ANDROID_HOME=$(sed -n 's/^sdk\.dir=//p' "$ROOT/android/local.properties" | tail -1)
    fi
fi
[[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME" ]] || fail \
    "Android SDK not found; run tools/windows/setup.ps1 or set ANDROID_HOME in WSL"
export ANDROID_HOME
export ANDROID_SDK_ROOT="$ANDROID_HOME"
NDK="$ANDROID_HOME/ndk/29.0.14206865"
[[ -f "$NDK/source.properties" ]] || fail "NDK 29.0.14206865 missing at $NDK; run tools/windows/setup.ps1"
export ANDROID_NDK_HOME="$NDK"
[[ -f "$ANDROID_HOME/platforms/android-36/android.jar" ]] || fail "Android platform 36 is missing"
[[ -f "$ANDROID_HOME/build-tools/36.0.0/lib/d8.jar" ]] || fail "Android Build Tools 36.0.0 are missing"

export NOITADROID_TARGET=android
if [[ ! -f "$ROOT/.local-deps/build/SDL2/libSDL2.so" ||
      ! -f "$ROOT/.local-deps/build/gl4es/obj/local/arm64-v8a/libGL.a" ||
      ! -f "$ROOT/.local-deps/src/SDL2/android-project/app/src/main/java/org/libsdl/app/SDLActivity.java" ||
      ! -d "$ROOT/.local-deps/src/gl4es/include/GL" ]]; then
    echo "Building SDL2 and gl4es dependencies..."
    bash tools/android/deps.sh
else
    echo "SDL2 and gl4es build outputs are present."
fi

uv run python -c 'import capstone, pefile; print("Python dependencies: capstone and pefile available")'

if [[ "$MODE" == public ]]; then
    toolchain_files=(
        "$ROOT/.local-deps/toolchain/assets/toolchain/VERSION"
        "$ROOT/.local-deps/toolchain/assets/toolchain/d8.jar"
        "$ROOT/.local-deps/toolchain/assets/toolchain/python/lib/python3.14/os.py"
        "$ROOT/.local-deps/toolchain/assets/toolchain/sysroot/usr/include/stdio.h"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libnd_llvm.so"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libnd_ld.so"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libnd_python.so"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libpython3.14.so"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libcapstone.so"
        "$ROOT/.local-deps/toolchain/jniLibs/arm64-v8a/libnd_innoextract.so"
    )
    toolchain_ready=1
    for file in "${toolchain_files[@]}"; do
        [[ -f "$file" ]] || { toolchain_ready=0; break; }
    done
    version_file="$ROOT/.local-deps/toolchain/assets/toolchain/VERSION"
    for version in "llvm 21.1.8" "python 3.14.9" "capstone 5.0.9" \
                   "pefile 2024.8.26" "d8 build-tools 36.0.0" "android-api 29"; do
        grep -Fxq "$version" "$version_file" 2>/dev/null || { toolchain_ready=0; break; }
    done
    if ((toolchain_ready)); then
        echo "Android on-device toolchain is present; reusing it."
    else
        echo "Building the Android on-device toolchain (LLVM can take about an hour and 10 GB)..."
        uv run tools/android/build_toolchain.py
    fi

    app_args=()
    if ((RELEASE)); then
        app_args+=(--release)
    fi
    uv run tools/android/build_app.py "${app_args[@]}"
    if ((RELEASE)); then
        artifact=$(find "$ROOT/build/android-app" -maxdepth 1 -type f -name 'noitadroid-*.apk' \
            -printf '%T@ %p\n' | sort -nr | head -1 | cut -d' ' -f2-)
    else
        artifact="$ROOT/build/android-app/noitadroid.apk"
    fi
else
    [[ -d "$NOITA_DIR" ]] || fail "Noita directory not found: $NOITA_DIR"
    [[ -f "$NOITA_DIR/noita.exe" && -f "$NOITA_DIR/msvcp120.dll" && -f "$NOITA_DIR/data/data.wak" ]] || \
        fail "Noita directory must contain noita.exe, msvcp120.dll and data/data.wak"
    exe_hash=$(sha256sum "$NOITA_DIR/noita.exe" | cut -d' ' -f1)
    dll_hash=$(sha256sum "$NOITA_DIR/msvcp120.dll" | cut -d' ' -f1)
    [[ "$exe_hash" == f0f5ffd1c64558663ac7cffaf689f4899732a56494c3530b806bf3357d094363 ]] || \
        fail "noita.exe is not GOG build 20250125-1640"
    [[ "$dll_hash" == 87c42ca155473e4e71857d03497c8cbc28fa8ff7f2c8d72e8a1f39b71078f608 ]] || \
        fail "msvcp120.dll does not match GOG build 20250125-1640"

    export NOITA_DIR
    for module in noita msvcp120; do
        uv run tools/discover.py "$module"
    done
    unset NOITADROID_TARGET
    uv run tools/build_all.py
    export NOITADROID_TARGET=android
    uv run tools/android/build_game.py
    artifact="$ROOT/build/android/noitadroid.apk"
fi

[[ -f "$artifact" ]] || fail "expected APK was not produced: $artifact"
unzip -t "$artifact" >/dev/null || fail "APK ZIP integrity check failed"

verify_dir=$(mktemp -d "$OUTPUT/.noitadroid-verify.XXXXXX")
trap 'rm -rf "$verify_dir"' EXIT
mapfile -t all_libs < <(unzip -Z1 "$artifact" | grep -E '^lib/[^/]+/[^/]+\.so$' || true)
((${#all_libs[@]} > 0)) || fail "APK has no packaged shared libraries"
for entry in "${all_libs[@]}"; do
    [[ "$entry" == lib/arm64-v8a/* ]] || fail "unexpected native ABI in APK: $entry"
done
unzip -q "$artifact" 'lib/arm64-v8a/*.so' -d "$verify_dir"
mapfile -t libs < <(find "$verify_dir/lib/arm64-v8a" -maxdepth 1 -type f -name '*.so' -print 2>/dev/null | sort)
((${#libs[@]} > 0)) || fail "APK has no arm64-v8a shared libraries"
READELF="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
[[ -x "$READELF" ]] || fail "NDK llvm-readelf not found at $READELF"
for lib in "${libs[@]}"; do
    machine=$("$READELF" -h "$lib" | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p' | head -1)
    [[ "$machine" == AArch64 ]] || fail "unexpected ELF architecture in $(basename "$lib"): $machine"
done

if [[ "$MODE" == game ]]; then
    destination="$OUTPUT/noitadroid-development.apk"
else
    destination="$OUTPUT/$(basename "$artifact")"
fi
if [[ "$(realpath "$artifact")" != "$(realpath -m "$destination")" ]]; then
    cp -f "$artifact" "$destination"
fi
echo "APK ZIP: valid"
echo "ELF ABI: arm64-v8a (${#libs[@]} shared libraries checked)"
echo "Artifact: $destination ($(du -h "$destination" | cut -f1))"
echo "SHA-256: $(sha256sum "$destination" | cut -d' ' -f1)"
echo "Finished: $(date -u +%FT%TZ)"
echo "Build log: $LOG"
