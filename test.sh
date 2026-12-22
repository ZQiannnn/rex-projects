#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
python3 Tests/localization.py
swiftflags=()
if [[ ${REX_BUILD_UNSANDBOXED:-0} == 1 ]]; then swiftflags+=(-disable-sandbox); fi
swiftc "${swiftflags[@]}" Sources/{Catalog,Localization,Rex,TailnetClient,TerminalReplay,TerminalImages,TerminalLinks,TerminalDrag,AgentList,AgentNotifications,MarkdownPreview,SessionHistory,Ink,AgentIcon,HostNavigation,LoginItems}.swift Tests/Checks.swift -o .build/checks
swiftc "${swiftflags[@]}" Sources/{Catalog,Localization,AppRelease}.swift Tests/UpdateCheck.swift -o .build/update-check
.build/update-check
unset REX_TEST_SOCKET
if [[ ${1:-} == --rex ]]; then
  rex=".build/Rex Projects.app/Contents/Helpers/Rex Server.app/Contents/MacOS/rex"
  [[ -x "$rex" ]] || rex="$(zsh server-path.sh)/Contents/MacOS/rex"
  export REX_TEST_BINARY="${rex:A}"
  dir=$(mktemp -d /tmp/rexp.XXXXXX)
  export REX_TEST_SOCKET="$dir/test.sock"
  touch "$dir/empty.lua"
  "$rex" server run --config "$dir/empty.lua" --listen "unix://$REX_TEST_SOCKET" --state-dir "$dir/state" --restore=false > "$dir/log" 2>&1 &
  server=$!
  function cleanup_test_server {
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
    rm -rf "$dir"
  }
  trap cleanup_test_server EXIT
  for i in {1..60}; do
    [[ -S "$REX_TEST_SOCKET" ]] && break
    sleep .1
  done
  [[ -S "$REX_TEST_SOCKET" ]] || { cat "$dir/log"; exit 1; }
fi
.build/checks
if [[ ${1:-} == --rex ]]; then
  export CARGO_TARGET_DIR="$PWD/.build/bridge"
  cargo build --manifest-path Bridge/Cargo.toml --locked --release
  swiftc "${swiftflags[@]}" Sources/{Catalog,Localization,Rex,TailnetClient,AgentEvents}.swift Tests/AgentEventCheck.swift -o .build/agent-check
  .build/agent-check
  python3 Tests/check_close.py
  python3 Tests/stream.py "$rex" "$CARGO_TARGET_DIR/release/rex-bridge"
fi
