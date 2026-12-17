#!/bin/zsh
set -eu
cd "${0:A:h}"
name="Rex Projects"
app=".build/$name.app"
identity=${REX_SIGN_IDENTITY:-$(zsh signing.sh)}
icons=.build/AppIcon.iconset
mkdir -p "$icons"
iconflags=()
if [[ ${REX_BUILD_UNSANDBOXED:-0} == 1 ]]; then iconflags+=(-disable-sandbox); fi
swift "${iconflags[@]}" Tools/DockIcon.swift
for n in 16 32 128 256 512; do
  sips -z $n $n .build/Dock.png --out "$icons/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) .build/Dock.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil --convert icns "$icons" --output .build/AppIcon.icns
# Always assemble fresh resources, leaving the last successful build available on failure.
work=$(mktemp -d "$PWD/.build/assemble.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
output="$app"
app="$work/$name.app"
bundle="$app/Contents/Resources/Route"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$bundle"
# Keep the third-party server outside public artifacts.
if [[ ${REX_EMBED_SERVER:-0} == 1 ]]; then
  server=$(zsh server-path.sh)
  ditto "$server" "$app/Contents/Helpers/Rex Server.app"
  codesign --verify --deep --strict "$app/Contents/Helpers/Rex Server.app"
fi
cp -p Route/{ai-route,route.py,storage.py,egress.py,controllers.py,clash.py,clearpath_gate.py,mihomo_guard.py,nikki.py,session_tools.py,claude-auto,codex-auto,pi-auto,pi_launch.py,pi-provider.mjs,xr,xl,sub-fallback.zsh,aliases.zsh} "$bundle/"
chmod +x "$bundle/pi-auto"
cp -R Route/dev-bin Route/dev-shell "$bundle/"
zsh runtime.sh "$app/Contents/Resources" "$identity"
ditto Shell "$app/Contents/Resources/Shell"
ditto Assets/en.lproj "$app/Contents/Resources/en.lproj"
cp LICENSE THIRD_PARTY.md "$app/Contents/Resources/Licenses/"
cp Tools/remote-history.{py,lua} .build/AppIcon.icns projects.lua install-server.sh "$app/Contents/Resources/"
zsh ghostty-deps.sh
swiftflags=()
if [[ ${REX_BUILD_UNSANDBOXED:-0} == 1 ]]; then swiftflags+=(--disable-sandbox); fi
swift build "${swiftflags[@]}" --scratch-path .build/native-spm -c release --jobs 8
bin=.build/native-spm/release
cp "$bin/RexProjects" "$app/Contents/MacOS/"
ditto "$bin/GhosttyKit_GhosttyTerminal.bundle" "$app/Contents/Resources/GhosttyKit_GhosttyTerminal.bundle"
licenses="$app/Contents/Resources/Licenses"
ditto .build/ghost/native/libghostty-spm/GhosttyKit.xcframework/macos-arm64_x86_64/Headers/Licenses "$licenses"
cp .build/ghost/native/libghostty-spm/LICENSE "$licenses/libghostty-spm.txt"
cp .build/ghost/native/DisplayLink/LICENSE "$licenses/DisplayLink.txt"
export CARGO_TARGET_DIR="$PWD/.build/bridge"
cargo build --manifest-path Bridge/Cargo.toml --locked --release
host=$(rustc -vV | awk '/^host:/ {print $2}')
cargo metadata --manifest-path Bridge/Cargo.toml --filter-platform "$host" --offline --locked --format-version 1 |
  python3 -c '
import json, sys, shutil
from pathlib import Path
for package in json.load(sys.stdin)["packages"]:
    if not package["source"]:
        continue
    folder = Path(sys.argv[1]) / (package["name"] + "-" + package["version"])
    folder.mkdir(parents=True, exist_ok=True)
    for license in Path(package["manifest_path"]).parent.glob("LICENSE*"):
        if license.is_file():
            shutil.copyfile(license, folder / license.name)
    if not any(folder.iterdir()):
        sys.exit("Missing license for " + folder.name)
' "$licenses/Rust"
cp "$CARGO_TARGET_DIR/release/rex-bridge" "$app/Contents/MacOS/"
codesign --force --timestamp=none --sign "$identity" "$app/Contents/MacOS/rex-bridge"
go -C Tailnet build -mod=readonly -trimpath -ldflags="-s -w" -o "$app/Contents/MacOS/rex-tailnet" .
codesign --force --timestamp=none --sign "$identity" "$app/Contents/MacOS/rex-tailnet"
go -C Tailnet list -mod=readonly -deps -f '{{with .Module}}{{.Path}} {{.Dir}}{{end}}' . | sort -u |
  while read -r dep root; do
    [[ -n "$root" && "$dep" != rex-projects/tailnet ]] || continue
    dest="$licenses/Go/$dep"
    mkdir -p "$dest"
    for notice in "$root"/{LICENSE*,COPYING*,NOTICE*}(N.); do cp "$notice" "$dest/"; done
  done
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>ATSApplicationFontsPath</key><string>Fonts</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>RexProjects</string>
<key>CFBundleIdentifier</key><string>local.zqian.rex-projects</string>
<key>CFBundleName</key><string>Rex Projects</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.9.18</string>
<key>CFBundleVersion</key><string>35</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
if [[ ${1:-} == dev ]]; then
  plutil -insert RexDevelopmentBuild -bool YES "$app/Contents/Info.plist"
  plutil -insert RexBuildDate -string "$(date '+%Y-%m-%d %H:%M')" "$app/Contents/Info.plist"
elif [[ -n ${REX_VERSION:-} ]]; then
  plutil -replace CFBundleShortVersionString -string "$REX_VERSION" "$app/Contents/Info.plist"
fi
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
if [[ -d "$output" ]]; then mv "$output" "$work/old.bundle"; fi
if ! mv "$app" "$output"; then
  if [[ -d "$work/old.bundle" ]]; then mv "$work/old.bundle" "$output"; fi
  exit 1
fi
app="$output"
if [[ ${1:-} == install ]]; then
  mkdir -p "$HOME/Applications"
  installed="$HOME/Applications/$name.app"
  # Replace the bundle as a unit to avoid stale renderer resources after upgrades.
  stage=$(mktemp -d "$HOME/Applications/.rex-install.XXXXXXXX")
  ditto "$app" "$stage/new.app"
  codesign --verify --deep --strict "$stage/new.app"
  if [[ -d "$installed" ]]; then mv "$installed" "$stage/old.bundle"; fi
  if ! mv "$stage/new.app" "$installed"; then
    if [[ -d "$stage/old.bundle" ]]; then mv "$stage/old.bundle" "$installed"; fi
    exit 1
  fi
  if [[ -d "$stage/old.bundle" ]]; then mv "$stage/old.bundle" ".build/previous-${stage:t}.bundle"; fi
  rmdir "$stage"
  # ditto preserves the old bundle directory date, which can leave IconServices
  # serving the original generic icon after an in-place upgrade.
  touch "$installed/Contents/Info.plist" "$installed/Contents" "$installed"
  codesign --verify --deep --strict "$installed"
  register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  if [[ -x "$register" ]]; then
    "$register" -u "$PWD/$app" >/dev/null 2>&1 || true
    "$register" -f "$installed"
  fi
fi
