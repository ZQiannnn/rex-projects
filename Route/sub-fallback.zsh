_rex_route_backend="${${(%):-%N}:A:h}/ai-route"
[[ -x "${_rex_route_backend:h:h}/Runtime/bin/python3" ]] || _rex_route_backend="${_rex_route_backend:h}/route.py"
# Menu-bar preferences and official local quota snapshots; no Magpie dependency.
_ai_native() {
  local agent=$1
  shift
  PATH="/usr/local/bin:/opt/homebrew/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 "$_rex_route_backend" "native-$agent" "$@"
}

_sub_out() {
  if [[ ! -x "$_rex_route_backend" ]]; then
    print -u2 "[$1] 未找到本地路由工具 → 原生"
    return 1
  fi
  PYTHONDONTWRITEBYTECODE=1 "$_rex_route_backend" decide "$1"
}

_chat() {
  PYTHONDONTWRITEBYTECODE=1 "$_rex_route_backend" run-api claude -- "$@"
}

_chat_codex() {
  PYTHONDONTWRITEBYTECODE=1 "$_rex_route_backend" run-api codex -- "$@"
}
