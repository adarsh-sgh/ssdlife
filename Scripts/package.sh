#!/bin/bash
# Local builds never contact Apple's notary service.
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:---local}"
if [[ $# -gt 1 ]]; then echo 'Expected at most one option.' >&2; exit 2; fi
case "$mode" in
    --local|--app-only) signing=(--sign - --timestamp=none) ;;
    --notarize)
        : "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile}"
        [[ "$SIGN_IDENTITY" == "Developer ID Application: "* ]] || {
            echo "Expected a Developer ID Application signing identity." >&2; exit 2;
        }
        signing=(--sign "$SIGN_IDENTITY" --timestamp)
        ;;
    *) echo 'Usage: Scripts/package.sh [--local|--app-only|--notarize]' >&2; exit 2 ;;
esac

swift build -c release --product SSDLife
mkdir -p dist
work=$(mktemp -d "$PWD/dist/.packaging.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/SSDLife.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 .build/release/SSDLife "$app/Contents/MacOS/"
cp Packaging/Info.plist "$app/Contents/"
cp Packaging/SSDLife.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --options runtime "${signing[@]}" "$app"
codesign --verify --strict --verbose "$app"

if [[ "$mode" != --app-only ]]; then
    mkdir "$work/image"
    ditto "$app" "$work/image/SSDLife.app"
    ln -s /Applications "$work/image/Applications"
    dmg="$work/SSDLife.dmg"
    hdiutil create -volname SSDLife -srcfolder "$work/image" -format UDZO "$dmg"
    if [[ "$mode" == --notarize ]]; then
        codesign "${signing[@]}" "$dmg"
        xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg"
        xcrun stapler validate "$dmg"
        spctl --assess --type open --context context:primary-signature -v "$dmg"
    fi
    hdiutil verify "$dmg"
    mv -f "$dmg" dist/SSDLife.dmg
    echo 'Created dist/SSDLife.dmg'
fi

if [[ -e dist/SSDLife.app ]]; then mv dist/SSDLife.app "$work/previous.app"; fi
mv "$app" dist/SSDLife.app
echo "Created dist/SSDLife.app ($(lipo -archs dist/SSDLife.app/Contents/MacOS/SSDLife))"
if [[ "$mode" != --notarize ]]; then
    echo 'Local ad hoc signature only. Do not publish this build.'
fi
