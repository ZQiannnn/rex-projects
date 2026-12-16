#!/bin/zsh
# Package a previously signed, app without rebuilding it.
set -eu
cd "${0:A:h}"
app=".build/Rex Projects.app"
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
arch=$(lipo -archs "$app/Contents/MacOS/RexProjects")
folder=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$folder"' EXIT
mkdir "$folder/disk"
ditto "$app" "$folder/disk/Rex Projects.app"
ln -s /Applications "$folder/disk/Applications"
hdiutil create -quiet -fs HFS+ -volname "Rex Projects" -srcfolder "$folder/disk" -format UDZO "$folder/output.dmg"
identity=${REX_SIGN_IDENTITY:-$(zsh signing.sh)}
keychain=()
if [[ -n ${REX_SIGN_KEYCHAIN:-} ]]; then keychain=(--keychain "$REX_SIGN_KEYCHAIN"); fi
codesign "${keychain[@]}" --timestamp=none --sign "$identity" "$folder/output.dmg"
codesign --verify --strict "$folder/output.dmg"
hdiutil verify -quiet "$folder/output.dmg"
dest=".build/Rex-Projects-$version-$arch.dmg"
mv "$folder/output.dmg" "$dest"
shasum -a 256 "$dest"
