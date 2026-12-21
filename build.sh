#!/usr/bin/env bash
#
# Сборка OpenTablet.ipa на macOS.
#
#   ./build.sh                     # автоматическая подпись (если настроен Xcode)
#   ./build.sh --team 9A2B3C4D5E   # manual/automatic с командой разработчика
#   ./build.sh --identity "Apple Distribution: You (TEAMID)" --method enterprise
#
set -euo pipefail

SCHEME="OpenTablet"
CONFIGURATION="Release"
DESTINATION="generic/platform=iOS"
METHOD="app-store"          # app-store | development | enterprise | ad-hoc
TEAM=""
IDENTITY=""
OUT_DIR="$(pwd)/build"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --team)       TEAM="$2"; shift 2 ;;
        --identity)   IDENTITY="$2"; shift 2 ;;
        --method)     METHOD="$2"; shift 2 ;;
        --out)        OUT_DIR="$2"; shift 2 ;;
        *) echo "Неизвестный аргумент: $1"; exit 1 ;;
    esac
done

command -v xcodegen >/dev/null || { echo "Нужен XcodeGen: brew install xcodegen"; exit 1; }
command -v xcodebuild >/dev/null || { echo "Нужен Xcode"; exit 1; }

echo "▸ Генерация проекта (XcodeGen)…"
xcodegen generate

ARCHIVE="$OUT_DIR/OpenTablet.xcarchive"
EXPORT_DIR="$OUT_DIR/export"
rm -rf "$ARCHIVE" "$EXPORT_DIR"

SIGN_ARGS=()
if [[ -n "$IDENTITY" ]]; then
    SIGN_ARGS+=(CODE_SIGN_IDENTITY="$IDENTITY")
fi
if [[ -n "$TEAM" ]]; then
    SIGN_ARGS+=(DEVELOPMENT_TEAM="$TEAM")
fi

echo "▸ Архивация ($CONFIGURATION, $DESTINATION)…"
xcodebuild archive \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "$DESTINATION" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    "${SIGN_ARGS[@]}"

# ExportOptions.plist
cat > "$OUT_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>$METHOD</string>
    <key>destination</key><string>export</string>
    <key>compileBitcode</key><false/>
    <key>stripSwiftSymbols</key><true/>
    <key>thinning</key><string>&lt;none&gt;</string>
PLIST

if [[ -n "$TEAM" ]]; then
    cat >> "$OUT_DIR/ExportOptions.plist" <<PLIST2
    <key>teamID</key><string>$TEAM</string>
    <key>signingStyle</key><string>automatic</string>
PLIST2
elif [[ -n "$IDENTITY" ]]; then
    cat >> "$OUT_DIR/ExportOptions.plist" <<PLIST3
    <key>teamID</key><string>${IDENTITY##*\(}</key>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>$IDENTITY</string>
PLIST3
fi

cat >> "$OUT_DIR/ExportOptions.plist" <<PLIST4
</dict>
</plist>
PLIST4

echo "▸ Экспорт IPA (метод: $METHOD)…"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OUT_DIR/ExportOptions.plist" \
    -allowProvisioningUpdates

IPA="$(find "$EXPORT_DIR" -name '*.ipa' | head -1)"
FINAL="$OUT_DIR/OpenTablet.ipa"
cp "$IPA" "$FINAL"

echo ""
echo "✔ Готово: $FINAL"
ls -lh "$FINAL"
