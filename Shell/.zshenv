# Load the normal startup files, then add short names for this interactive shell.
typeset -g _rex_projects_route="${ZDOTDIR:h}/Route"
if [[ -n ${REX_PROJECTS_ZDOTDIR-} ]]; then
    export ZDOTDIR="$REX_PROJECTS_ZDOTDIR"
else
    unset ZDOTDIR
fi
unset REX_PROJECTS_ZDOTDIR
if [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]]; then source "${ZDOTDIR:-$HOME}/.zshenv"; fi
if [[ -o interactive ]]; then
    _rex_projects_shortcuts() {
        precmd_functions=("${(@)precmd_functions:#_rex_projects_shortcuts}")
        unfunction _rex_projects_shortcuts
        if ! whence -w codex-auto >/dev/null; then
            function codex-auto { "$_rex_projects_route/codex-auto" "$@" }
        fi
        if ! whence -w claude-auto >/dev/null; then
            function claude-auto { "$_rex_projects_route/claude-auto" "$@" }
        fi
        local key
        for key in cc fcc cr cx xr xl pi; do
            (( ${+aliases[$key]} || ${+functions[$key]} )) && continue
            case "$key" in
                pi)  function pi  { "$_rex_projects_route/pi-auto" "$@" } ;;
                cc)  function cc  { "$_rex_projects_route/claude-auto" "$@" } ;;
                fcc) function fcc { "$_rex_projects_route/claude-auto" --model fable "$@" } ;;
                cr)  function cr  { "$_rex_projects_route/claude-auto" --resume "$@" } ;;
                cx)  function cx  { "$_rex_projects_route/codex-auto" "$@" } ;;
                xr)  function xr  { "$_rex_projects_route/codex-auto" resume "$@" } ;;
                xl)  function xl  { "$_rex_projects_route/codex-auto" resume --last "$@" } ;;
            esac
        done
    }
    typeset -ga precmd_functions
    precmd_functions+=(_rex_projects_shortcuts)
fi
