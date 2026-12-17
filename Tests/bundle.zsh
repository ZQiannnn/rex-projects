#!/bin/zsh
set -eu
cd "${0:A:h:h}"
app=".build/Rex Projects.app"
r="$app/Contents/Resources"
codesign --verify --strict --deep "$app"
test -x "$app/Contents/MacOS/rex-tailnet"
test -s "$r/Licenses/Go/tailscale.com/LICENSE"
for exe in Runtime/bin/python3 Runtime/lib/libpython3.12.dylib; do
  codesign --verify --strict "$r/$exe"
done
test -s "$r/Fonts/MapleMono-NF-CN-Regular.ttf"
home=$(mktemp -d "$PWD/.build/checkhome.XXXXXXXX")
trap 'rm -rf "$home"' EXIT
for action in status 'egress show'; do
  env -i HOME="$home" PATH=/usr/bin:/bin "$r/Route/ai-route" ${=action} > "$home/status.json"
  "$r/Runtime/bin/python3" -I -B -c 'import json, sys
data = json.load(sys.stdin)
assert isinstance(data,dict) and "error" not in data
if sys.argv[1] == "status":
    assert sorted(data["agents"]) == ["claude", "codex"]
else:
    assert "chain" in data' "$action" < "$home/status.json"
done
codesign --verify --strict --deep "$app"
python3 -B Tests/shortcuts.py "$app"
echo 'PASS signed app, isolated AI Route, egress policy and font'
