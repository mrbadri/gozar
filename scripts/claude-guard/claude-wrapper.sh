#!/bin/sh
# GOZAR_GUARDED_CLAUDE
#
# Run Claude Code only through Gozar's guarded proxy. Gozar's kill switch lives
# in vpn-router and `vpn protected-run`; this wrapper keeps the real binary in a
# sandbox that can reach only the guarded localhost CONNECT proxy. If the VPN
# exit and time zone are not verified, the router refuses Claude's domains.
# Verify the route inside that sandbox before starting Claude. After login or
# reboot, router files may still exist even though the proxy is stopped.
set -eu

vpn_error() {
    printf 'Claude VPN (Gozar): %s\n' "$*" >&2
    exit 75
}

privacy_error() {
    printf 'Claude workspace access: %s\n' "$*" >&2
    exit 77
}

real="$HOME/.local/bin/claude-real"
if [ ! -f "$real" ] || [ ! -x "$real" ] || [ ! -s "$real" ]; then
    printf 'Claude VPN (Gozar): Claude Code is missing at %s. Reinstall Claude Code.\n' "$real" >&2
    exit 127
fi

[ -x /usr/bin/sandbox-exec ] ||
    vpn_error 'The macOS network sandbox is unavailable. Claude was not started.'

# Use the macOS account home even when a caller supplies a different HOME.
account_record=$(/usr/bin/dscl . -read "/Users/$(/usr/bin/id -un)" NFSHomeDirectory 2>/dev/null) ||
    privacy_error 'Could not determine the macOS home directory. Claude was not started.'
case "$account_record" in
    'NFSHomeDirectory: /'*) account_home=${account_record#NFSHomeDirectory: } ;;
    *) privacy_error 'Could not determine the macOS home directory. Claude was not started.' ;;
esac

private_workspace="${account_home%/}/Documents/0-code/1-personal/claude-patcher"
physical_workspace=$({ CDPATH= cd -P "$private_workspace" && /bin/pwd -P; } 2>/dev/null) ||
    physical_workspace="$private_workspace"
private_parent=${private_workspace%/*}
physical_parent=${physical_workspace%/*}

base_profile='(version 1)
    (allow default)
    (deny network*)
    (deny file-read* file-write*
        (subpath (param "PRIVATE_WORKSPACE"))
        (subpath (param "PHYSICAL_WORKSPACE")))
    (deny file-read-data
        (literal (param "PRIVATE_PARENT"))
        (literal (param "PHYSICAL_PARENT")))'

run_sandboxed() {
    # The sandbox restricts opens, so reject descriptors the caller already
    # opened inside the private folder before handing them to Claude.
    open_files=$(/usr/sbin/lsof -nP -p "$$" -Fn 2>/dev/null) ||
        privacy_error 'Could not verify inherited file access. Claude was not started.'
    while IFS= read -r entry; do
        case "$entry/" in
            n"$private_workspace/"*|n"$physical_workspace/"*)
                privacy_error 'A file from the excluded folder is already open. Start Claude without that file.'
                ;;
        esac
    done <<OPEN_FILES
$open_files
OPEN_FILES

    exec /usr/bin/sandbox-exec \
        -D "PRIVATE_WORKSPACE=$private_workspace" -D "PHYSICAL_WORKSPACE=$physical_workspace" \
        -D "PRIVATE_PARENT=$private_parent" -D "PHYSICAL_PARENT=$physical_parent" \
        -p "$@"
}

# Orca and shells use these flags to discover the CLI even when the VPN is off.
if [ "$#" -eq 1 ]; then
    case "$1" in
        --version|-v|--help|-h)
            cd /
            run_sandboxed "$base_profile" "$real" "$@"
            ;;
        --vpn-check) cd / ;;
    esac
fi

working_dir=$(/bin/pwd -P) || privacy_error 'Could not verify the working directory. Claude was not started.'
case "$working_dir/" in
    "$private_workspace/"*|"$physical_workspace/"*)
        privacy_error 'This folder is excluded from Claude Code. Start Claude in a different folder.'
        ;;
esac

inherits_claude_guard() {
    /usr/bin/python3 -I - "$private_workspace" "$physical_workspace" 2>/dev/null <<'PY'
import ctypes
import os
import sys

check = ctypes.CDLL(None).sandbox_check
check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
process = os.getpid()
unfiltered, path_filter = 0, 1

def workspace_denied(path):
    return (
        check(process, b"file-read-data", path_filter, path) == 1
        and check(process, b"file-write-data", path_filter, path) == 1
        and check(process, b"file-read-data", path_filter, os.path.dirname(path)) == 1
    )

guarded = (
    check(process, None, unfiltered) == 1
    and check(process, b"network-outbound", unfiltered) == 1
    and all(workspace_denied(os.fsencode(path)) for path in sys.argv[1:])
)
sys.exit(0 if guarded else 1)
PY
}

if [ "${1:-}" = mcp ] && [ "${2:-}" = add ] && inherits_claude_guard; then
    exec "$real" "$@"
fi

gozar="$HOME/Applications/Gozar.app/Contents/Resources/cli/laptop-vpn.sh"
if [ ! -x "$gozar" ]; then
    gozar="$HOME/.local/bin/vpn"
fi
[ -x "$gozar" ] || vpn_error 'Gozar is unavailable. Install or restore Gozar and connect the VPN.'

state="${LAPTOP_VPN_STATE:-$HOME/.config/laptop-vpn}"
[ -s "$state/protection.json" ] ||
    vpn_error 'Enable Kill Switch in Gozar, connect the VPN, then retry.'
if [ -e "$state/guarded-disconnect" ] || [ ! -s "$state/router.json" ]; then
    vpn_error 'The VPN is off or still starting. Open Gozar and click Connect, then retry.'
fi

# Ask Gozar to validate the guard configuration and return its proxy. macOS
# cannot stack two sandbox-exec profiles, so apply both policies to Claude in
# one profile. Gozar startup messages go to stderr to keep Orca stdout clean.
proxy=$("$gozar" protected-run /bin/sh -c 'printf "%s\n" "$HTTPS_PROXY" >&3' 3>&1 1>&2) ||
    vpn_error 'Gozar could not start its guarded proxy. Check Kill Switch and reconnect the VPN.'
case "$proxy" in
    http://127.0.0.1:[0-9]*) ;;
    *) vpn_error 'The guarded proxy is unavailable. Open Gozar and reconnect the VPN.' ;;
esac

no_proxy="localhost,127.0.0.1,::1"
export HTTP_PROXY="$proxy" HTTPS_PROXY="$proxy" ALL_PROXY="$proxy" NO_PROXY="$no_proxy"
export http_proxy="$proxy" https_proxy="$proxy" all_proxy="$proxy" no_proxy
online_profile="$base_profile"'
    (allow network-outbound (remote ip "localhost:*"))
    (allow network-inbound (local ip "localhost:*"))
    (allow network-outbound (remote unix-socket))'

run_sandboxed "$online_profile" /bin/sh -c '
    vpn_error() {
        printf "Claude VPN (Gozar): %s\n" "$*" >&2
        exit 75
    }

    state=$1
    shift
    port=${HTTPS_PROXY##*:}
    router_pid=$(/usr/bin/plutil -extract pid raw -o - "$state/router.json" 2>/dev/null) ||
        vpn_error "Gozar router state is incomplete. Open Gozar and reconnect the VPN."
    case "$router_pid" in
        ""|*[!0-9]*) vpn_error "Gozar router state is invalid. Open Gozar and reconnect the VPN." ;;
    esac
    if ! /usr/sbin/lsof -nP -a -p "$router_pid" -iTCP:"$port" -sTCP:LISTEN -Fc 2>/dev/null |
        /usr/bin/grep -qx cvpn-router; then
        vpn_error "The guarded proxy is not listening. Open Gozar and click Connect, then retry."
    fi

    # Verify end-to-end TLS without sending credentials or making a model call.
    probe_route() {
        result=0
        status=$(/usr/bin/curl -q --silent --proxy "$HTTPS_PROXY" --noproxy "" \
            --proto "=https" --connect-timeout 5 --max-time "$1" --output /dev/null \
            --write-out "%{http_connect} %{http_code}" https://api.anthropic.com/) || result=$?
    }
    retry_deadline=$(( $(/bin/date +%s) + 15 ))
    probe_route 6
    if [ "$result" -eq 28 ]; then
        probe_route 8
    fi

    # A temporary Kill Switch block can clear when Gozar verifies the route again.
    # Retry only the protected preflight after a proxy CONNECT 403.
    retries=0
    while [ "${status%% *}" = 403 ] && [ "$retries" -lt 7 ]; do
        remaining=$((retry_deadline - $(/bin/date +%s)))
        [ "$remaining" -gt 2 ] || break
        /bin/sleep 2
        remaining=$((retry_deadline - $(/bin/date +%s)))
        [ "$remaining" -gt 0 ] || break
        [ "$remaining" -le 6 ] || remaining=6
        retries=$((retries + 1))
        probe_route "$remaining"
    done

    case "$status" in
        "403 "*) vpn_error "Kill Switch blocked the connection. Connect Gozar. If already connected, run vpn timezone sync and retry." ;;
        "502 "*) vpn_error "The Gozar proxy could not reach the API. Reconnect Gozar and retry." ;;
    esac
    case "$result:$status" in
        "0:200 429") vpn_error "The API is reachable through Gozar and returned HTTP 429. Wait a moment and retry." ;;
        "0:200 5"??) vpn_error "The API is reachable through Gozar and returned a server error. Retry shortly." ;;
        "0:200 "[234]??) ;;
        7:*) vpn_error "The guarded proxy is not listening. Open Gozar and click Connect, then retry." ;;
        28:*) vpn_error "The connection timed out through Gozar. Check the VPN connection and retry." ;;
        35:*|51:*|60:*|77:*) vpn_error "TLS verification failed through Gozar. Check the Mac clock and try again." ;;
        *) vpn_error "The VPN route to the API could not be verified. Open Gozar, check the connection, and retry." ;;
    esac

    if [ "$#" -eq 2 ] && [ "$2" = "--vpn-check" ]; then
        printf "Claude VPN (Gozar): The guarded connection to the Claude API is ready.\n"
        exit 0
    fi
    exec "$@"
' claude-gozar "$state" "$real" "$@"
