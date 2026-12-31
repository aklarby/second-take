# Distributing Second Take

[Back to Second Take](../README.md) · [Data and cleanup](Data.md)

## Local checks

Run `swift test` and `swift test -c release` from the package root. The tests use fictional photos, videos and metadata. Build the local app with `./build-macos.sh` and use **Explore Sample Library** to test comparison, saved choices and Shared Albums without opening a real library.

Run `./build-macos.sh --dmg` for a universal preview image. Its filename ends in `-local.dmg`. Keep it for local testing. The optional **Second Take checks** workflow on GitHub runs the tests and verifies the local packaging steps on a Mac runner.

## Sign and notarize

Build from a clean export of the reviewed commit. The build strips debug paths, verifies the Intel and Apple silicon slices and packages the executable, icon, sample sheet, license and app metadata. Keep signing keys, credentials, notarization logs and user libraries outside the source tree.

The hardened app needs the [Photos Library entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.photos-library) to request access. The build checks the usage description and verifies the embedded entitlement on every signed architecture before it creates the disk image. Notarization alone does not exercise the permission prompt. Test the initial request with a disposable library. Use the same Developer ID for updates so macOS can recognize the app.

Set `DEVELOPER_ID` to the full name of your Developer ID Application certificate and `NOTARY_PROFILE` to your existing notarytool Keychain profile. The certificate holder and team are visible in a signed download. See [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

```sh
./build-macos.sh --dmg --identity "$DEVELOPER_ID"
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
image="dist/SecondTake-$version-universal.dmg"
xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
```

Continue only after Apple accepts the submission. Inspect the notarization log, staple the ticket, validate the image, and calculate the checksum after stapling.

```sh
xcrun stapler staple "$image"
xcrun stapler validate "$image"
codesign --verify --strict --verbose=2 "$image"
hdiutil verify "$image"
spctl --assess --type open --context context:primary-signature -vv "$image"
cp "$image" dist/SecondTake.dmg
(cd dist && shasum -a 256 SecondTake.dmg > SecondTake.dmg.sha256)
```

## Publish the download

Mount the disk image read-only and verify the app signature, Gatekeeper assessment, bundled resources and Applications shortcut. Check both processor architectures and inspect the bundle for local paths and private data. Exercise changes to Photos only with a disposable test library and explicit permission.

Tag the tested commit with the version prefixed by `v`. Attach only `SecondTake.dmg` and `SecondTake.dmg.sha256` to that GitHub Release. These stable names keep the README links working. Download both files again and verify the published checksum, signature, notarization ticket and Gatekeeper result.
