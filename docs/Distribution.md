# Distributing Second Take

[Back to Second Take](../README.md) · [Data and cleanup](Data.md)

## Local checks

Run `swift test` and `swift test -c release` from the package root. The tests use fictional photos, videos and metadata. Build the local app with `./build-macos.sh` and use **Explore Sample Library** to test comparison, saved choices and Shared Albums without opening a real library.

Run `./build-macos.sh --dmg` for a universal preview image. Its filename ends in `-local.dmg`. Keep it for local testing. The optional **Second Take checks** workflow on GitHub runs the tests and verifies the local packaging steps on a Mac runner.

## Photos access and signing

Build from a clean export of the reviewed commit. The build strips debug paths, verifies the Intel and Apple silicon slices and packages the executable, icon, sample sheet, license and app metadata. Keep signing keys, credentials, notarization logs and user libraries outside the source tree.

The hardened app needs the [Photos Library entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.photos-library) to request access. The build checks the usage description and verifies the embedded entitlement on every signed architecture before it creates the disk image. Notarization alone does not exercise the permission prompt. Test the initial request with a disposable library. Use the same Developer ID for updates so macOS can recognize the app.

## Software updates

The build verifies the pinned [Sparkle](https://sparkle-project.org/documentation/) archive in `build/` and signs the embedded helpers, framework and app in that order. Local previews are ad hoc signed. Keep them out of public downloads.

The first updater build is 1.1.2 (build 4). Install it once by hand over 1.1.1. On the second launch, Sparkle asks about automatic checks. **Second Take → Automatically Check for Updates** changes this preference. When enabled, Sparkle checks about once a day while the app is running. Users approve each installation. Profiling and package installers are disabled.

The app reads [appcast.xml](https://aklarby.github.io/second-take/appcast.xml) from GitHub Pages. The feed contains the app identifier, build number, display version, minimum macOS version, plain-text notes and a signed DMG URL for a specific release tag. Sparkle verifies the feed and the download before unpacking it. The first publication activates the feed.

## Prepare the signing Mac

- Use an authorized Developer ID Application certificate and a [notarytool Keychain profile](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Set `DEVELOPER_ID` to the full certificate name and `NOTARY_PROFILE` to the profile name. The certificate holder and team are visible on the download. Use the same identity for subsequent versions.
- Sparkle uses the login Keychain account `com.aklarby.SecondTake`. Its public key is `SUPublicEDKey` in `Resources/Info.plist`. Keep a protected backup of the private key outside the repository. On a replacement Mac, restore the same key with Sparkle’s `generate_keys --account com.aklarby.SecondTake` tool and its import option. Never upload signing material to GitHub. The release script stops if the public keys differ.
- For publication, sign in to the GitHub CLI with release, workflow and Pages permissions on `aklarby/second-take`. The Pages site is dedicated to the update feed. The first publish enables Actions-based Pages if needed.

## Release

Increase both `CFBundleShortVersionString` and the integer `CFBundleVersion` in `Resources/Info.plist` for each new release. Start from a clean checkout. Save public release notes as a plain-text file outside the checkout.

To build, sign, submit the DMG to Apple for notarization and verify the signed release locally, run

```sh
./release-macos.sh --prepare /path/to/notes.txt
```

This leaves the DMG, checksum and signed feed under `dist/v<version>/`. Verify the app from a writable Applications folder on a clean Mac. Test an upgrade from the previous Sparkle build, relaunch and check again. Check both Intel and Apple silicon before advertising support.

To run the full process and publish the current GitHub main commit in one command, run

```sh
./release-macos.sh --publish /path/to/notes.txt
```

This builds from the commit, notarizes, staples and signs the final image for Sparkle, then creates a GitHub Release with exactly `SecondTake.dmg`, `SecondTake.dmg.sha256` and `appcast.xml`. The stable download name keeps the README link working. The command starts **Publish signed update feed** on main and checks that the live feed matches the signed file byte for byte.

If Pages deployment fails after publication, rerun only that workflow on main. It fetches the latest stable release’s feed without modifying it. Never edit a signed XML file or replace a published DMG. Use a higher build number and a new tag to correct a release.
