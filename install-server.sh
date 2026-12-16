#!/bin/zsh -f
# Only invoked on request. Keep the vendor bundle out of the signed client.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
url=https://dl.superlogical.com/public/rex-app/stable/Rex-1.0.0-2275.dmg
sha=6c3919eec1b5cca825a98fcbbcc49369d9663ae091cf3ec81db4a14d40a46dbd
root="$HOME/Library/Application Support/Rex Projects/Server"
target="$root/Rex Server.app"
requirement='anchor apple generic and identifier "com.superlogical.rex.server" and certificate leaf[subject.OU] = "AG92C3PT77"'
verify_server() {
  [[ -d "$1" && ! -L "$1" && -x "$1/Contents/MacOS/rex" ]] || return 1
  codesign --verify --deep --strict -R="$requirement" "$1" || return 1
  lipo "$1/Contents/MacOS/rex" -verify_arch "$(uname -m)"
}
mkdir -p "$root"
[[ -d "$root" && ! -L "$root" && -O "$root" ]] || exit 1
if [[ -e "$target" || -L "$target" ]]; then
  verify_server "$target"
  exit 0
fi
work=$(mktemp -d "$root/.setup.XXXXXXXX")
mount="$work/volume"
cleanup() {
  # Never recurse into a mount that failed to detach.
  if [[ -d "$mount" ]]; then
    hdiutil detach -quiet "$mount" 2>/dev/null || true
    rmdir "$mount" 2>/dev/null || return 0
  fi
  rm -rf "$work"
}
trap cleanup EXIT
curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  --connect-timeout 15 --max-time 180 --max-filesize 90000000 "$url" -o "$work/official.dmg"
[[ $(shasum -a 256 < "$work/official.dmg" | cut -d' ' -f1) == "$sha" ]] || exit 1
mkdir "$mount"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/official.dmg"
sourceApp="$mount/Rex.app/Contents/Helpers/Rex Server.rex"
verify_server "$sourceApp"
ditto "$sourceApp" "$work/Rex Server.app"
verify_server "$work/Rex Server.app"
# Rename within the same filesystem. Never overwrite an existing installation.
mv -n "$work/Rex Server.app" "$root/"
verify_server "$target"
