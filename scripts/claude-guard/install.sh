#!/bin/bash
# Install the guarded `claude` wrapper for Gozar's kill switch.
#
# When this folder changes, update docs/CLAUDE-VPN.md and
# .claude/skills/claude-vpn/SKILL.md in the same change.
#
#   scripts/claude-guard/install.sh
#
# It installs:
#   ~/.local/guarded/claude-wrapper.sh                  the wrapper template
#   ~/.local/guarded/bin/repair-claude-wrapper.sh       restores it after updates
#   ~/.local/bin/claude                                 the wrapper Orca/terminal run
#   ~/.local/bin/claude-real                            the real Claude Code binary
#   ~/Library/LaunchAgents/ir.mrbadri.gozar.claude-wrapper.plist
#
# Run it again after changing this folder. It is safe to run repeatedly.
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
home="${HOME:?}"
bin_dir="$home/.local/bin"
guarded="$home/.local/guarded"
real="$bin_dir/claude-real"
bin="$bin_dir/claude"
template="$guarded/claude-wrapper.sh"
repair="$guarded/bin/repair-claude-wrapper.sh"
label="ir.mrbadri.gozar.claude-wrapper"
plist="$home/Library/LaunchAgents/$label.plist"

/usr/bin/install -d -m 755 "$bin_dir" "$guarded" "$guarded/bin" "$home/Library/LaunchAgents"
/usr/bin/install -S -m 755 "$root/claude-wrapper.sh" "$template"
/usr/bin/install -m 755 "$root/repair-claude-wrapper.sh" "$repair"

# Preserve whatever Claude Code installed at ~/.local/bin/claude as the real
# binary. Never move our own wrapper onto itself.
if [ -e "$bin" ] || [ -L "$bin" ]; then
    if ! grep -q 'GOZAR_GUARDED_CLAUDE' "$bin" 2>/dev/null; then
        if [ -L "$bin" ] && [ "$(readlink "$bin")" = "$real" ]; then
            rm -f "$bin"
        else
            mv -f "$bin" "$real"
        fi
    fi
fi

if [ ! -f "$real" ] || [ ! -x "$real" ] || [ ! -s "$real" ]; then
    newest="$(find "$home/.local/share/claude/versions" -maxdepth 1 -type f -perm -111 -size +1M -print 2>/dev/null |
              sort -V | tail -1)"
    if [ -n "$newest" ]; then
        ln -sfn "$newest" "$real"
    fi
fi

/usr/bin/install -S -m 755 "$template" "$bin"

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
    <string>/tmp/gozar-claude-wrapper.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/gozar-claude-wrapper.log</string>
</dict>
</plist>
PLIST

if ! grep -q 'repair-claude-wrapper.sh' "$home/.zshenv" 2>/dev/null; then
    cat >>"$home/.zshenv" <<'ZSHENV'

# >>> gozar claude guard >>>
if [ -x "$HOME/.local/guarded/bin/repair-claude-wrapper.sh" ] && [ -e "$HOME/.local/bin/claude-real" ]; then
    "$HOME/.local/guarded/bin/repair-claude-wrapper.sh" >/dev/null 2>&1 || true
fi
# <<< gozar claude guard <<<
ZSHENV
fi

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"
launchctl kickstart -k "gui/$(id -u)/$label" 2>/dev/null || true

printf 'Installed the guarded claude wrapper.\n'
printf '  wrapper: %s\n' "$bin"
printf '  real:    %s\n' "$real"
printf '  repair:  %s\n' "$repair"
printf '  plist:   %s\n' "$plist"
printf 'Verify:  whence -p claude   (expect %s)\n' "$bin"
