# Producing a release for direct download

The release command sends the disk image to Apple for notarization. It requires an Apple Developer Program team, a **Developer ID Application** certificate and private key in Keychain, and a stored `notarytool` credential profile. Check the version and bundle ID in `Packaging/Info.plist` before releasing. Keep credentials outside the repository.

```sh
# One-time interactive Keychain setup
xcrun notarytool store-credentials SSDLife-Notary

# Replace the example identity with the exact name from Keychain
SIGN_IDENTITY="Developer ID Application: Example Name (TEAMID)" \
NOTARY_PROFILE="SSDLife-Notary" Scripts/package.sh --notarize
```

The script signs the hardened app and disk image, waits for Apple's decision, staples and validates the ticket on the DMG, and checks the image. Publish only the **DMG** after all checks succeed. Earlier outputs may remain after a failed command. Before shipping, download the actual release through a browser on a separate Mac and test the full installation flow, first launch, disk readings, notification consent, login, and removal.

See [Apple’s packaging guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Regenerating the icon

The compiled icon is included. To rebuild it from the AppKit vector source after changing the artwork, run the following commands.

```sh
mkdir -p .build/SSDLife.iconset
swift Packaging/Icon.swift .build/SSDLife.iconset
iconutil -c icns .build/SSDLife.iconset -o Packaging/SSDLife.icns
```
