#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
configuration=release
make_dmg=0
universal=0
identity=-
while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) configuration=debug ;;
        --dmg) make_dmg=1 ;;
        --universal) universal=1 ;;
        --identity) shift; identity="$1" ;;
        *) echo "Usage: ./build-macos.sh [--debug] [--universal] [--dmg] [--identity 'Developer ID Application: …']" >&2; exit 2 ;;
    esac
    shift
done
build=(swift build -c "$configuration" --product SecondTake)
if [[ $universal == 1 ]]; then build+=(--arch arm64 --arch x86_64); fi
"${build[@]}"
binary="$("${build[@]}" --show-bin-path)/SecondTake"
stage="$(mktemp -d "$PWD/.build/pack.XXXXXXXX")"
app="$stage/Second Take.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/SecondTake"
if [[ $universal == 1 ]]; then
    architectures="$(lipo -archs "$app/Contents/MacOS/SecondTake")"
    for arch in arm64 x86_64; do
        [[ " $architectures " == *" $arch "* ]] || { echo "Missing architecture $arch" >&2; exit 1; }
    done
fi
cp Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
cp Resources/Summer.png "$app/Contents/Resources/"
swift Tools/DrawIcon.swift "$stage/SecondTake.iconset"
iconutil -c icns "$stage/SecondTake.iconset" -o "$app/Contents/Resources/SecondTake.icns"
if [[ "$identity" == - ]]; then
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict --verbose=1 "$app"
if [[ -e "Second Take.app" ]]; then
    existing="$(plutil -extract CFBundleIdentifier raw "Second Take.app/Contents/Info.plist")"
    [[ "$existing" == com.aklarby.SecondTake ]] || { echo "Unrelated bundle in the way." >&2; exit 1; }
    mv "Second Take.app" "$stage/previous-build"
fi
mv "$app" .
echo "Built $PWD/Second Take.app"
if [[ $make_dmg == 1 ]]; then
    version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
    mkdir -p dist "$stage/installer"
    ditto "Second Take.app" "$stage/installer/Second Take.app"
    ln -s /Applications "$stage/installer/Applications"
    dmg="dist/Second-Take-$version.dmg"
    hdiutil create -ov -volname "Second Take" -srcfolder "$stage/installer" -format UDZO "$dmg"
    if [[ "$identity" != - ]]; then codesign --sign "$identity" --timestamp "$dmg"; fi
    hdiutil verify "$dmg"
    echo "Built $PWD/$dmg"
fi
# mktemp created this private staging folder for the successful build.
case "$stage" in "$PWD"/.build/pack.????????) rm -rf -- "$stage" ;; esac
