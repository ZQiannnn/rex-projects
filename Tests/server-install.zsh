#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
app="$PWD/.build/Rex Projects.app"
script="$app/Contents/Resources/install-server.sh"
test -s "$script"
home=$(mktemp -d "$PWD/.build/Server Test.XXXXXXXX")
trap 'rm -rf "$home"' EXIT
target="$home/Library/Application Support/Rex Projects/Server/Rex Server.app"
# A partial, untrusted installation must never be silently overwritten.
mkdir -p "$target"
if HOME="$home" /bin/zsh -f "$script"; then exit 1; fi
rmdir "$target"
HOME="$home" /bin/zsh -f "$script"
test -x "$target/Contents/MacOS/rex"
before=$(stat -f %i "$target")
HOME="$home" /bin/zsh -f "$script"
test "$before" = "$(stat -f %i "$target")"
codesign --verify --deep --strict "$target"
"$target/Contents/MacOS/rex" version
test ! -e "$home/Applications/Rex.app"
codesign --verify --deep --strict "$app"
echo 'PASS first-run terminal service install, signature, existing bundle and retry'
