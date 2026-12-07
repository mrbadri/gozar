#!/bin/sh
# Restore the guarded `claude` wrapper after a Claude Code update replaces
# ~/.local/bin/claude with a new version symlink or binary.
set -eu

bin="$HOME/.local/bin/claude"
real="$HOME/.local/bin/claude-real"
template="$HOME/.local/guarded/claude-wrapper.sh"
marker="GOZAR_GUARDED_CLAUDE"
lock="$HOME/.local/guarded/.repair.lock"

if [ ! -f "$template" ]; then
    echo "missing wrapper template: $template" >&2
    exit 1
fi

if [ -f "$bin" ] && grep -q "$marker" "$bin" 2>/dev/null; then
    exit 0
fi

if ! mkdir "$lock" 2>/dev/null; then
    exit 0
fi
trap 'rmdir "$lock" 2>/dev/null || true' EXIT INT TERM

if [ -f "$bin" ] && grep -q "$marker" "$bin" 2>/dev/null; then
    exit 0
fi

if [ -L "$bin" ]; then
    target=$(readlink "$bin" || true)
    if [ -n "$target" ] && [ "$target" != "$real" ] && [ -f "$target" ] &&
       [ -x "$target" ] && [ -s "$target" ]; then
        ln -sfn "$target" "$real"
        rm -f "$bin"
    else
        rm -f "$bin"
    fi
elif [ -f "$bin" ] && [ -x "$bin" ] && [ -s "$bin" ]; then
    mv -f "$bin" "$real"
elif [ -e "$bin" ]; then
    rm -f "$bin"
fi

if [ ! -f "$real" ] || [ ! -x "$real" ] || [ ! -s "$real" ]; then
    newest=$(find "$HOME/.local/share/claude/versions" -maxdepth 1 -type f -perm -111 -size +1M -print 2>/dev/null |
             sort -V | tail -1)
    if [ -n "$newest" ]; then
        ln -sfn "$newest" "$real"
    fi
fi

tmp="$bin.tmp.$$"
cp "$template" "$tmp"
chmod 755 "$tmp"
mv -f "$tmp" "$bin"
