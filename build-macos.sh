#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
configuration=release
make_dmg=0
universal=0
identity=-
usage() {
    echo "Usage: ./build-macos.sh [--debug] [--universal] [--dmg] [--identity 'Developer ID Application: …']" >&2
    exit 2
}
while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) configuration=debug ;;
        --dmg) make_dmg=1; universal=1 ;;
        --universal) universal=1 ;;
        --identity)
            [[ $# -ge 2 && "$2" == "Developer ID Application: "* ]] || usage
            shift
            identity="$1" ;;
        *) usage ;;
    esac
    shift
done
if [[ "$configuration" == debug && ( "$make_dmg" == 1 || "$identity" != - ) ]]; then usage; fi

mkdir -p .build
# Finder metadata on synced folders can invalidate nested code signatures.
pack_root="${TMPDIR:-/tmp}"
stage="$(mktemp -d "$pack_root/second-take-pack.XXXXXXXX")"
cleanup_stage() {
    case "$stage" in "$pack_root"/second-take-pack.????????) rm -rf -- "$stage" ;; esac
}
trap cleanup_stage EXIT

source ./sparkle.sh
prepare_sparkle "$stage/sparkle"
sparkle_flags=(-Xswiftc -DSPARKLE -Xswiftc "-F$stage/sparkle" -Xlinker "-F$stage/sparkle"
               -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
build=(swift build -c "$configuration" --product SecondTake "${sparkle_flags[@]}")
if [[ $universal == 1 ]]; then build+=(--arch arm64 --arch x86_64); fi
"${build[@]}"
binary="$("${build[@]}" --show-bin-path)/SecondTake"

# Stage only the files a recipient needs, separately from local libraries and tests.
app="$stage/image/Second Take.app"
executable="$app/Contents/MacOS/SecondTake"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ "$configuration" == release ]]; then
    # SwiftPM's debug map can expose absolute source and object paths.
    xcrun strip -S -o "$executable" "$binary"
    for prefix in "$(pwd -P)/" "$HOME/" "$stage/"; do
        if [[ "$prefix" != // ]] && LC_ALL=C grep -aqF -e "$prefix" "$executable"; then
            echo "The compiled app contains a local build path." >&2
            exit 1
        fi
    done
else
    cp "$binary" "$executable"
fi
if [[ $universal == 1 ]]; then
    for cpu in arm64 x86_64; do lipo "$executable" -verify_arch "$cpu"; done
fi
cp -X Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
purpose="$(plutil -extract NSPhotoLibraryUsageDescription raw -expect string -o - "$app/Contents/Info.plist")"
[[ -n "$purpose" ]] || { echo "Missing Photos usage description." >&2; exit 1; }
cp -X Resources/Summer.png "$app/Contents/Resources/"
cp -X LICENSE "$app/Contents/Resources/SecondTake-LICENSE"
swift Tools/DrawIcon.swift "$stage/SecondTake.iconset"
iconutil -c icns "$stage/SecondTake.iconset" -o "$app/Contents/Resources/SecondTake.icns"
embed_sparkle "$stage/sparkle" "$app/Contents" "$identity"
chmod -R a+rX,go-w "$stage/image"
umask 022

signature=(--force --sign "$identity")
if [[ "$identity" != - ]]; then signature+=(--timestamp); fi
# Ad hoc builds cannot use library validation with an embedded framework.
app_sign=("${signature[@]}")
if [[ "$identity" != - ]]; then app_sign+=(--options runtime); fi
codesign "${app_sign[@]}" --entitlements Resources/SecondTake.entitlements "$app"
codesign --verify --deep --strict "$app"
verify_sparkle "$app/Contents" "$executable"
# Gatekeeper and notarization do not check whether PhotoKit can prompt the user.
architectures="$(lipo -archs "$executable")"
photos='com\.apple\.security\.personal-information\.photos-library'
for cpu in $architectures; do
    codesign --display --arch "$cpu" --xml --entitlements - "$app" > "$stage/signed.plist"
    if [[ ! -s "$stage/signed.plist" ]] ||
        [[ "$(plutil -extract "$photos" raw -expect bool -o - "$stage/signed.plist")" != true ]]; then
        echo "Missing Photos Library entitlement for $cpu." >&2
        exit 1
    fi
done
if [[ $make_dmg == 0 ]]; then
    if [[ -e "Second Take.app" || -L "Second Take.app" ]]; then
        [[ ! -L "Second Take.app" && "$(plutil -extract CFBundleIdentifier raw "Second Take.app/Contents/Info.plist")" == com.aklarby.SecondTake ]] ||
            { echo "Unrelated bundle in the way." >&2; exit 1; }
        mv "Second Take.app" "$stage/previous-build"
    fi
    mv "$app" .
    echo "Built $PWD/Second Take.app"
    exit 0
fi

# A local preview must never replace a previously signed release image.
mkdir -p dist
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
name="SecondTake-$version-universal"
if [[ "$identity" == - ]]; then name="$name-local"; fi
ln -s /Applications "$stage/image/Applications"
hdiutil create -quiet -volname "Second Take" -srcfolder "$stage/image" -fs HFS+ -format UDZO "$stage/$name.dmg"
codesign "${signature[@]}" "$stage/$name.dmg"
codesign --verify --strict "$stage/$name.dmg"
hdiutil verify -quiet "$stage/$name.dmg"
mv "$stage/$name.dmg" dist/
echo "Built $PWD/dist/$name.dmg"
