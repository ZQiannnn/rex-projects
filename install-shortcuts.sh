#!/bin/zsh
set -eu
bundle="$HOME/Applications/Rex Projects.app/Contents/Resources/Route"
mkdir -p "$HOME/.local/bin"
for name in cx xr xl; do
  sourceFile="$bundle/$name"
  if [[ $name == cx ]]; then sourceFile="$bundle/codex-auto"; fi
  [[ -x "$sourceFile" ]] || { print -u2 "未找到 $sourceFile"; exit 1; }
  dest="$HOME/.local/bin/$name"
  if [[ -L "$dest" && "$(readlink "$dest")" == "$sourceFile" ]]; then continue; fi
  if [[ -e "$dest" || -L "$dest" ]] || command -v "$name" >/dev/null; then
    print -u2 "保留已有命令 $name"
    continue
  fi
  ln -s "$sourceFile" "$dest"
done
