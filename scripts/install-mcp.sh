#!/bin/bash
# Register gozar-mcp with the agents on this Mac.
#
#   scripts/install-mcp.sh            register with Claude Code and print the config for others
#   scripts/install-mcp.sh --print    only print the config
#   scripts/install-mcp.sh --remove   remove the Claude Code registration
set -euo pipefail

cd "$(dirname "$0")/.."

server=""
for candidate in \
  "$HOME/Applications/Gozar.app/Contents/MacOS/gozar-mcp" \
  "build/Gozar.app/Contents/MacOS/gozar-mcp" \
  ".build/release/gozar-mcp" \
  ".build/debug/gozar-mcp"; do
  if [[ -x "$candidate" ]]; then server="$candidate"; break; fi
done

if [[ -z "$server" ]]; then
  printf 'gozar-mcp not found. Build it first:\n  scripts/build-app.sh\n' >&2
  exit 1
fi
server="$(cd "$(dirname "$server")" && pwd)/$(basename "$server")"

mode="${1:-install}"
case "$mode" in
  --print) ;;
  --remove)
    if command -v claude >/dev/null 2>&1; then
      claude mcp remove gozar || true
    fi
    printf 'removed the gozar registration from Claude Code\n'
    exit 0
    ;;
  install|--install) ;;
  *)
    printf 'usage: scripts/install-mcp.sh [--print | --remove]\n' >&2
    exit 2
    ;;
esac

if [[ "$mode" == "install" ]]; then
  if command -v claude >/dev/null 2>&1; then
    claude mcp remove gozar >/dev/null 2>&1 || true
    claude mcp add gozar -- "$server"
    printf 'registered with Claude Code as "gozar"\n'
  else
    printf 'the claude command is not installed; use the config below\n'
  fi
fi

cat <<EOF

Gozar MCP server: $server

Claude Code (already done above if claude is installed):
  claude mcp add gozar -- "$server"

opencode (~/.config/opencode/opencode.jsonc):
  "mcp": {
    "gozar": { "type": "local", "command": ["$server"], "enabled": true }
  }

Any other MCP client (stdio):
  command: $server
  args:    none

Try it without an agent:
  "$server" --status
  "$server" --tools
  "$server" --call gozar_status '{}'

The server needs no arguments. It finds Gozar's settings in ~/.config/laptop-vpn
and the binaries next to itself. Override with GOZAR_MCP_VPN, GOZAR_MCP_GOZARCTL,
GOZAR_MCP_CONF_DIR or LAPTOP_VPN_STATE.
EOF
