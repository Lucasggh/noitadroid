#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.local/bin:$PATH"
ROOT=$(pwd)
[[ -d "$ROOT/android" && -d "$ROOT/tools/windows" ]] || {
    echo "run setup.sh from the repository root" >&2
    exit 1
}
SDK_ROOT="$HOME/Android/Sdk"

while (($#)); do
    case "$1" in
        --sdk-root)
            (($# >= 2)) || { echo "--sdk-root requires a path" >&2; exit 2; }
            SDK_ROOT=$2
            shift 2
            ;;
        *)
            echo "unknown setup option: $1" >&2
            exit 2
            ;;
    esac
done

mkdir -p "$SDK_ROOT"
SDK_ROOT=$(cd "$SDK_ROOT" && pwd)
echo "Installing Linux build prerequisites..."
sudo apt-get update
sudo apt-get install -y \
    build-essential clang lld cmake ninja-build make rsync git curl unzip zip \
    openjdk-17-jdk libsdl2-dev libgles-dev libegl-dev innoextract \
    python3 python3-pip python3-venv file

if ! command -v uv >/dev/null 2>&1; then
    echo "Installing uv for the current WSL user..."
    curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="$HOME/.local/bin" sh
fi

SDKMANAGER=$(command -v sdkmanager || true)
if [[ -z "$SDKMANAGER" ]]; then
    for candidate in "$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager" \
                    "$SDK_ROOT/cmdline-tools/bin/sdkmanager"; do
        if [[ -x "$candidate" ]]; then
            SDKMANAGER=$candidate
            break
        fi
    done
fi
if [[ -z "$SDKMANAGER" ]]; then
    cat >&2 <<EOF
Android command-line tools were not found.
Install Google's Linux command-line tools into:
  $SDK_ROOT/cmdline-tools/latest/
Then run this setup script again. Do not copy the Windows SDK into WSL.
EOF
    exit 1
fi

echo "Review and accept the Android SDK licenses interactively..."
"$SDKMANAGER" --sdk_root="$SDK_ROOT" --licenses

echo "Installing Android SDK/NDK packages..."
"$SDKMANAGER" --sdk_root="$SDK_ROOT" --install \
    "platform-tools" "platforms;android-36" "build-tools;36.0.0" "ndk;29.0.14206865"

NDK="$SDK_ROOT/ndk/29.0.14206865"
[[ -f "$NDK/source.properties" ]] || { echo "NDK installation is incomplete: $NDK" >&2; exit 1; }
tmp="$ROOT/android/local.properties.tmp"
sdk_property=$(python3 -c 'import sys; print(sys.argv[1].replace("\\", "\\\\").replace(" ", "\\ ").replace(":", "\\:").replace("=", "\\=").replace("#", "\\#").replace("!", "\\!"))' "$SDK_ROOT")
printf 'sdk.dir=%s\n' "$sdk_property" > "$tmp"
mv "$tmp" "$ROOT/android/local.properties"

echo "Environment setup complete."
echo "  Android SDK: $SDK_ROOT"
echo "  Android NDK: $NDK"
echo "  Java: $(java -version 2>&1 | head -1)"
echo "  uv: $(uv --version)"
