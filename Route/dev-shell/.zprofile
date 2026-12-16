ZDOTDIR="${_ai_route_profile_root:-$HOME}"
unset _ai_route_profile_root
if [[ -r "$ZDOTDIR/.zprofile" ]]; then source "$ZDOTDIR/.zprofile"; fi
if [[ -z "${AI_ROUTE_ORIGINAL_ZDOTDIR-}" && "$ZDOTDIR" == "$HOME" ]]; then unset ZDOTDIR; fi
if [[ -n "${AI_ROUTE_DEV_BIN-}" ]]; then path=("$AI_ROUTE_DEV_BIN" "${(@)path:#$AI_ROUTE_DEV_BIN}"); fi
