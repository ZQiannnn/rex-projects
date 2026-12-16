#!/bin/zsh
# Local builds use the user's existing signed server bundle, never a copy in Git.
set -eu
for app in \
  "${REX_SERVER_BUNDLE:-}" \
  "$HOME/Library/Application Support/Rex Projects/Server/Rex Server.app" \
  "$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app" \
  "$HOME/Applications/Rex Projects.app/Contents/Helpers/Rex Server.app" \
  "$HOME/Applications/Rex.app/Contents/Helpers/Rex Server.rex" \
  "/Applications/Rex.app/Contents/Helpers/Rex Server.rex"; do
  [[ -n "$app" && -x "$app/Contents/MacOS/rex" ]] || continue
  codesign --verify --deep --strict -R='anchor apple generic and identifier "com.superlogical.rex.server" and certificate leaf[subject.OU] = "AG92C3PT77"' "$app" || continue
  print -r -- "$app"
  exit 0
done
echo '未找到签名有效的 Rex Server，请将 REX_SERVER_BUNDLE 指向本机官方 Server 包。' >&2
exit 1
