# Only non-interactive login shells need a second PATH update after path_helper.
_ai_route_shell_root="$ZDOTDIR"
ZDOTDIR=${AI_ROUTE_ORIGINAL_ZDOTDIR:-$HOME}
if [[ -r "$ZDOTDIR/.zshenv" ]]; then source "$ZDOTDIR/.zshenv"; fi
if [[ -o login && ! -o interactive ]]; then
    _ai_route_profile_root="$ZDOTDIR"
    ZDOTDIR="$_ai_route_shell_root"
else
    if [[ -z "${AI_ROUTE_ORIGINAL_ZDOTDIR-}" && "$ZDOTDIR" == "$HOME" ]]; then unset ZDOTDIR; fi
    if [[ -n "${AI_ROUTE_DEV_BIN-}" ]]; then path=("$AI_ROUTE_DEV_BIN" "${(@)path:#$AI_ROUTE_DEV_BIN}"); fi
fi
unset _ai_route_shell_root
