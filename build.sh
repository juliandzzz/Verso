#!/usr/bin/env bash
set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

CONFIG="debug"
RUN_APP=false
TARGET_FILE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -R|--release) CONFIG="release"; shift ;;
        -d|--debug)   CONFIG="debug"; shift ;;
        -r|--run)     RUN_APP=true; shift ;;
        *)            TARGET_FILE="$1"; shift ;;
    esac
done

echo "==> [1/4] Building Rust verso-core (release)..."
(cd "$DIR/crates/verso-core" && cargo build --release)

echo "==> [2/4] Building Verso ($CONFIG)..."
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_DIR="$DIR/build/$CONFIG/Verso.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/SharedSupport"

echo "==> [3/4] Assembling $APP_DIR..."
cp -f "$BIN_DIR/Verso" "$APP_DIR/Contents/MacOS/Verso"
chmod +x "$APP_DIR/Contents/MacOS/Verso"
cp -f "$DIR/Sources/VersoApp/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
rm -f "$APP_DIR/Contents/Resources/Verso.icns"
cp -f "$DIR/Sources/VersoApp/Resources/Icons/"*.icns "$APP_DIR/Contents/Resources/"
xcrun actool "$DIR/Sources/VersoApp/Resources/AppIcon.icon" \
    --compile "$APP_DIR/Contents/Resources" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --platform macosx \
    --minimum-deployment-target 26.0 \
    --output-format human-readable-text \
    --errors --warnings \
    --output-partial-info-plist "$DIR/build/$CONFIG/AppIcon-Info.plist"
printf "APPLVrso" > "$APP_DIR/Contents/PkgInfo"
cp -f "$DIR/scripts/displayline" "$APP_DIR/Contents/SharedSupport/displayline"
chmod +x "$APP_DIR/Contents/SharedSupport/displayline"

echo "==> [4/4] Ad-hoc signing $APP_DIR..."
codesign --force --deep --sign - "$APP_DIR"
echo "==> Built: $APP_DIR"

if [[ "$RUN_APP" == true ]]; then
    if [[ -n "$TARGET_FILE" ]]; then
        open -a "$APP_DIR" "$TARGET_FILE"
    else
        open "$APP_DIR"
    fi
fi
