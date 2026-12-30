#!/bin/bash
# Builds Mantel into build/. It never installs anything.
#
#   scripts/build-app.sh [--dev] [--without-satchel]
#
#   --dev               builds “Mantel Dev”: its own app id, throwaway data, no real shortcuts or clipboard
#   --without-satchel   leaves Satchel out
#
#   BUILD=12 scripts/build-app.sh   gives Mantel and Grab that build number. Without it, 1
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD="${BUILD:-1}"
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { echo "BUILD has to be a number, such as 12 or 1.2.3." >&2; exit 2; }
NAME="Mantel"; ID="local.mantel.app"; SATCHEL=1
for option in "$@"; do case "$option" in
    --dev) NAME="Mantel Dev"; ID="local.mantel.dev" ;;
    --without-satchel) SATCHEL=0 ;;
    *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac; done
# macOS remembers permissions by signature. MANTEL_SIGNER="certificate name" keeps them across builds. Without it, the app is signed ad hoc.
SIGNER="${MANTEL_SIGNER:-}"
KIT="family-kit"; SATCHEL_APP="${SATCHEL_APP:-satchel/Satchel.app}"; SATCHEL_LICENCE="LICENSE"
if [[ $SATCHEL = 1 && ! -d "$SATCHEL_APP" ]]; then echo "Satchel isn’t built, so it is left out. See satchel/README.md."; SATCHEL=0; fi

stage() { echo "  ${SECONDS}s $1"; }
swift build -c release --product Mantel
swift build -c release --product Grab
stage "compiled"
BIN="$(swift build -c release --show-bin-path)"

# Put together beside the old one, which stays until this one is signed and checked.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mantel-build.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
APP="$WORK/$NAME.app"; C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources" "$C/Helpers"
install -m 755 "$BIN/Mantel" "$C/MacOS/Mantel"
cp Resources/icons/*.png "$KIT"/Pictures/*.png "$C/Resources/"
cp Resources/Acknowledgements.txt "$C/Resources/"
G="$C/Helpers/Grab.app/Contents"
mkdir -p "$G/MacOS"
install -m 755 "$BIN/Grab" "$G/MacOS/Grab"
# Names of functions take up half of each program. Crash reports can be read with the full copies.
mkdir -p "$WORK/symbols"
cp "$BIN/Mantel" "$BIN/Grab" "$WORK/symbols/"
strip -x "$C/MacOS/Mantel" "$G/MacOS/Grab"
if [[ $SATCHEL = 1 ]]; then
    ditto "$SATCHEL_APP" "$C/Helpers/Satchel.app"
    # Hides its Dock icon until its window opens.
    plutil -replace LSUIElement -bool true "$C/Helpers/Satchel.app/Contents/Info.plist"
    cp "$SATCHEL_LICENCE" "$C/Resources/Satchel licence (GPL 3).txt"
fi

PLIST="$G/Info.plist"; plutil -create xml1 "$PLIST"
put() { plutil -insert "$1" "-$2" "$3" "$PLIST"; }
put CFBundleName string Grab; put CFBundleIdentifier string "$ID.grab"; put CFBundleExecutable string Grab
put CFBundlePackageType string APPL; put CFBundleInfoDictionaryVersion string 6.0; put CFBundleShortVersionString string 0.1; put CFBundleVersion string "$BUILD"
put LSMinimumSystemVersion string 27.0; put LSUIElement bool true; put NSPrincipalClass string NSApplication; put NSHighResolutionCapable bool true

PLIST="$C/Info.plist"; plutil -create xml1 "$PLIST"
put CFBundleName string "$NAME"; put CFBundleDisplayName string "$NAME"; put CFBundleIdentifier string "$ID"
put CFBundleExecutable string Mantel; put CFBundlePackageType string APPL; put CFBundleInfoDictionaryVersion string 6.0
put CFBundleDevelopmentRegion string en; put CFBundleShortVersionString string 0.1; put CFBundleVersion string "$BUILD"
put LSMinimumSystemVersion string 27.0; put LSUIElement bool true; put NSPrincipalClass string NSApplication
put NSHighResolutionCapable bool true; put LSApplicationCategoryType string public.app-category.utilities
put NSAppleEventsUsageDescription string "Lantern can switch macOS between light and dark appearance at sunset."

# Making the icon takes a few seconds, so it is kept until the art changes.
ICON=".build/icon-$(cat art/mantel.png art/make_icon.py | shasum | cut -c1-12)"
if [[ ! -f "$ICON/Assets.car" ]]; then
    python3 art/make_icon.py "$WORK"; mkdir -p "$WORK/icon"
    xcrun actool "$WORK/AppIcon.icon" "$WORK/Assets.xcassets" --compile "$WORK/icon" --platform macosx --minimum-deployment-target 27.0 \
        --app-icon AppIcon --accent-color AccentColor --output-partial-info-plist "$WORK/icon.plist" > "$WORK/icon.log" || { cat "$WORK/icon.log"; exit 1; }
    rm -rf "$ICON"; mv "$WORK/icon" "$ICON"
fi
cp "$ICON/Assets.car" "$ICON/AppIcon.icns" "$C/Resources/"
stage "icon"
put CFBundleIconFile string AppIcon; put CFBundleIconName string AppIcon; put NSAccentColorName string AccentColor

sign() { codesign --force --timestamp=none --sign "${SIGNER:--}" "$@" 2>&1 | { grep -v 'replacing existing signature' || true; }; }
if [[ $SATCHEL = 1 ]]; then
    S="$C/Helpers/Satchel.app/Contents"
    # The parts don't depend on each other. The app around them does.
    { find "$S/PlugIns" -type f \( -name '*.dylib' -o -name '*.so' \) -print0; find "$S/Frameworks" -mindepth 1 -maxdepth 1 -print0; } \
        | xargs -0 -n 5 -P 4 codesign --force --timestamp=none --sign "${SIGNER:--}" 2>/dev/null
    sign "$C/Helpers/Satchel.app"
fi
sign "$C/Helpers/Grab.app"
sign "$APP"
codesign --verify --deep --strict "$APP"
stage "signed and checked"

mkdir -p build/symbols
rm -rf "build/$NAME.app" "build/symbols/$NAME"
mv "$APP" "build/$NAME.app"
mv "$WORK/symbols" "build/symbols/$NAME"
echo "Built build/$NAME.app ($(du -sh "build/$NAME.app" | cut -f1 | tr -d ' ')), signed $([[ -n "$SIGNER" ]] && echo "with $MANTEL_SIGNER" || echo "ad hoc")"
