(( ${path[(Ie)$HOME/.local/bin]} )) || export PATH="$HOME/.local/bin:$PATH"
source "${${(%):-%N}:A:h}/sub-fallback.zsh"
unalias claude cc fcc codex cr fcr 2>/dev/null
unset _chat_key

claude() { _ai_native claude "$@"; }

cc() { if _sub_out claude; then _chat "$@"; else _ai_native claude "$@"; fi; }
fcc() { if _sub_out claude Fable; then _chat --model fable "$@"; else _ai_native claude --model fable "$@"; fi; }
alias cr='cc --resume' fcr='fcc --resume'

codex() {
  if _sub_out codex; then _chat_codex "$@"; else _ai_native codex "$@"; fi
}
