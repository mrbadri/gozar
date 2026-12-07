#!/bin/bash
# Install the guarded `agy` (Antigravity CLI) wrapper for Gozar's kill switch.
#
# When this folder changes, update docs/ANTIGRAVITY-VPN.md and
# .claude/skills/antigravity-vpn/SKILL.md in the same change.
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
home="${HOME:?}"
bin_dir="$home/.local/bin"
guarded="$home/.local/guarded"
real="$bin_dir/agy-real"
bin="$bin_dir/agy"
template="$guarded/agy-wrapper.sh"
repair="$guarded/bin/repair-agy-wrapper.sh"
label="ir.mrbadri.gozar.agy-wrapper"
plist="$home/Library/LaunchAgents/$label.plist"

if [ ! -e "$bin" ] && [ ! -e "$real" ]; then
    printf 'Antigravity CLI not found at %s\n' "$bin" >&2
    exit 1
fi

/usr/bin/install -d -m 755 "$bin_dir" "$guarded" "$guarded/bin" "$home/Library/LaunchAgents"
/usr/bin/install -m 755 "$root/agy-wrapper.sh" "$template"
/usr/bin/install -m 755 "$root/repair-agy-wrapper.sh" "$repair"

if [ -e "$bin" ] || [ -L "$bin" ]; then
    if ! grep -q 'GOZAR_GUARDED_AGY' "$bin" 2>/dev/null; then
        if [ -L "$bin" ] && [ "$(readlink "$bin")" = "$real" ]; then
            rm -f "$bin"
        else
            mv -f "$bin" "$real"
        fi
    fi
fi

if [ ! -f "$real" ] || [ ! -x "$real" ] || [ ! -s "$real" ]; then
    printf 'The real Antigravity CLI is missing at %s\n' "$real" >&2
    exit 1
fi

/usr/bin/install -m 755 "$template" "$bin"

cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/sh</string>
        <string>$repair</string>
    </array>
    <key>WatchPaths</key>
    <array>
        <string>$bin</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StartInterval</key>
    <integer>5</integer>
    <key>ThrottleInterval</key>
    <integer>1</integer>
    <key>StandardOutPath</key>
    <string>/tmp/gozar-agy-wrapper.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/gozar-agy-wrapper.log</string>
</dict>
</plist>
PLIST

# Point the CLI's http.proxy at Gozar's local SOCKS router so the OAuth token
# exchange does not dial Google directly from inside the sandbox.
if [ -x /usr/bin/python3 ]; then
    /usr/bin/python3 - "$home" <<'PY'
import json, os, sys
home = sys.argv[1]
settings = os.path.join(home, ".gemini", "antigravity-cli", "settings.json")
port = 1080
try:
    with open(os.path.join(home, ".config", "laptop-vpn", "connection.json")) as f:
        port = json.load(f).get("local_socks_port", port)
except Exception:
    pass
os.makedirs(os.path.dirname(settings), exist_ok=True)
try:
    with open(settings) as f:
        data = json.load(f)
except Exception:
    data = {}
data["http.proxy"] = f"socks5://127.0.0.1:{port}"
with open(settings, "w") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
fi

if ! grep -q 'repair-agy-wrapper.sh' "$home/.zshenv" 2>/dev/null; then
    cat >>"$home/.zshenv" <<'ZSHENV'

# >>> gozar agy guard >>>
if [ -x "$HOME/.local/guarded/bin/repair-agy-wrapper.sh" ] && [ -e "$HOME/.local/bin/agy-real" ]; then
    "$HOME/.local/guarded/bin/repair-agy-wrapper.sh" >/dev/null 2>&1 || true
fi
# <<< gozar agy guard <<<
ZSHENV
fi

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"
launchctl kickstart -k "gui/$(id -u)/$label" 2>/dev/null || true

printf 'Installed the guarded agy wrapper.\n'
printf '  wrapper: %s\n' "$bin"
printf '  real:    %s\n' "$real"
printf '  repair:  %s\n' "$repair"
printf 'For the Google/Antigravity API tunnel, run once:\n  sudo %s/install-google-tunnel.sh\n' "$root"
