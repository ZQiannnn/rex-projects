#!/bin/zsh -f
# Switch the existing installation in /Applications or ~/Applications to this checkout.
set -eu
cd "${0:A:h}"
flags=()
if [[ ${REX_BUILD_UNSANDBOXED:-0} == 1 ]]; then flags+=(-disable-sandbox); fi
if [[ -z ${REX_SIGN_IDENTITY:-} && ! -s "$HOME/Library/Application Support/Rex Projects/Signing/identity.sha1" ]]; then
  export REX_SIGN_IDENTITY=-
fi
if [[ -z ${REX_PYTHON_ROOT:-} ]]; then
  roots=("$HOME"/.local/share/uv/python/cpython-3.12.<->-macos-$(uname -m)-none(Nn))
  if (( ${#roots} )); then export REX_PYTHON_ROOT="$roots[-1]"; fi
fi
./build.sh dev
zsh Tests/bundle.zsh
swiftc "${flags[@]}" Sources/{Catalog,Localization,AppRelease}.swift Tools/InstallDev.swift -o .build/install-dev
exec .build/install-dev
