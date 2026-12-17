#!/bin/zsh -f
set -eu
cd "${0:A:h}"
mkdir -p .build
flags=()
if [[ ${REX_BUILD_UNSANDBOXED:-0} == 1 ]]; then flags+=(-disable-sandbox); fi
if [[ ${1:-} == --live ]]; then
    swiftc "${flags[@]}" Sources/{Catalog,Localization,AppRelease}.swift Tests/UpdateCheck.swift -o .build/update-check
    exec .build/update-check --live
fi

# The updater replaces its own bundle. Never point it at an installed app or the normal build.
work=$(mktemp -d "$PWD/.build/update-preview.XXXXXXXX")
app="$work/Rex Projects.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp docs/images/icon.png "$app/Contents/Resources/"
ditto Assets/en.lproj "$app/Contents/Resources/en.lproj"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RexProjects</string>
<key>CFBundleIdentifier</key><string>local.zqian.rex-projects</string>
<key>CFBundleName</key><string>Rex Update Test</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.0.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
swiftc "${flags[@]}" Sources/{Catalog,Localization,Ink,AppRelease,AppUpdates}.swift Tests/UpdatePreview.swift -o "$app/Contents/MacOS/RexProjects"
codesign --force --timestamp=none --sign - "$app"
echo "更新测试副本 $app"
open -n "$app"
