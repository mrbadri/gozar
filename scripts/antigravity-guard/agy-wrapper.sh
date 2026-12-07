#!/bin/sh
# GOZAR_GUARDED_AGY
#
# Run the Antigravity CLI (`agy`) only through Gozar's guarded proxy, the same
# kill switch Claude uses. External traffic is allowed only through the local
# guarded CONNECT proxy; localhost and Unix sockets stay open for local tools.
# If Gozar is not in guard mode, external network stays blocked.
set -eu

real="$HOME/.local/bin/agy-real"
if [ ! -f "$real" ] || [ ! -x "$real" ] || [ ! -s "$real" ]; then
    echo "agy: the real Antigravity CLI is missing at $real; reinstall Antigravity" >&2
    exit 127
fi

gozar="$HOME/Applications/Gozar.app/Contents/Resources/cli/laptop-vpn.sh"
if [ ! -x "$gozar" ]; then
    gozar="$(command -v vpn 2>/dev/null || true)"
fi

state="${LAPTOP_VPN_STATE:-$HOME/.config/laptop-vpn}"
if [ -n "$gozar" ] && [ -x "$gozar" ] && [ -f "$state/router.json" ] &&
   "$gozar" protection-mode 2>/dev/null | grep -qx guard; then
    exec "$gozar" protected-run /bin/bash -c 'exec -a agy "$0" "$@"' "$real" "$@"
fi

if [ -x /usr/bin/sandbox-exec ]; then
    no_proxy="localhost,127.0.0.1,::1"
    exec /usr/bin/env HTTP_PROXY= HTTPS_PROXY= ALL_PROXY= NO_PROXY="$no_proxy" \
        http_proxy= https_proxy= all_proxy= no_proxy="$no_proxy" \
        /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*) (allow network-outbound (remote ip "localhost:*")) (allow network-inbound (local ip "localhost:*")) (allow network-outbound (remote unix-socket))' /bin/bash -c 'exec -a agy "$0" "$@"' "$real" "$@"
fi

echo "agy: no network sandbox is available; refusing to run unguarded" >&2
exit 127
