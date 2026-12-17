(( ${path[(Ie)$HOME/.local/bin]} )) || export PATH="$HOME/.local/bin:$PATH"
source "${${(%):-%N}:A:h}/sub-fallback.zsh"
unalias claude cc codex cr 2>/dev/null
unset _chat_key

claude() { _ai_native claude "$@"; }

cc() { if _sub_out claude; then _chat "$@"; else _ai_native claude "$@"; fi; }
if (( ! ${+aliases[cl]} && ! ${+functions[cl]} )); then
  function cl { cc --continue "$@" }
fi
alias cr='cc --resume'

codex() {
  if _sub_out codex; then _chat_codex "$@"; else _ai_native codex "$@"; fi
}
