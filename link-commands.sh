#!/bin/zsh
# Optional cutover of the *existing* shell entry points. No daemon or policy changes.
set -eu
bundle="$HOME/Applications/Rex Projects.app/Contents/Resources/Route"
names=(ai-route claude-auto codex-auto ai-route-aliases.zsh sub-fallback.zsh)
files=(ai-route claude-auto codex-auto aliases.zsh sub-fallback.zsh)
destinations=()
for i in {1..5}; do
  if (( i < 4 )); then dir="$HOME/.local/bin"; else dir="$HOME/.config/zsh"; fi
  target="$dir/$names[$i]"
  if [[ ! -x "$bundle/ai-route" || ! -f "$bundle/$files[$i]" ]]; then
    echo "请先安装 Rex Projects" >&2
    exit 1
  fi
  if [[ -e "$target" && ! -L "$target" ]]; then
    echo "保留现有普通文件，未修改 $target" >&2
    exit 1
  fi
  destinations+=("$target")
  print -r -- "$target -> $bundle/$files[$i]"
done
if [[ ${1:-} != --apply ]]; then
  echo '仅预览。正式切换时加 --apply。'
  exit 0
fi
backupRoot="$HOME/Library/Application Support/Rex Projects/Backups"
mkdir -p "$HOME/.local/bin" "$HOME/.config/zsh" "$backupRoot"
backup=$(mktemp -d "$backupRoot/links.XXXXXX")
for i in {1..5}; do
  dest="$destinations[$i]"
  if [[ -L "$dest" ]]; then cp -P "$dest" "$backup/$names[$i]"; fi
  ln -sfn "$bundle/$files[$i]" "$dest"
done
print -r -- "旧链接保存在 $backup。新终端生效。"
