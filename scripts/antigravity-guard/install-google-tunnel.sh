#!/bin/bash
# Install the local SNI-aware TLS passthrough for Google/Antigravity API hosts.
# Run as root:
#
#   sudo scripts/antigravity-guard/install-google-tunnel.sh
#
# It maps the API hosts to 127.0.0.1 in /etc/hosts and listens on 127.0.0.1:443;
# the SNI in each TLS ClientHello selects the real hostname, and the connection
# is forwarded through Gozar's local SOCKS (127.0.0.1:1080) and the VPN.
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
target="/usr/local/libexec/gozar-sni-tunnel.py"
plist="/Library/LaunchDaemons/ir.mrbadri.gozar.sni-tunnel.plist"
label="ir.mrbadri.gozar.sni-tunnel"
old_label="ir.mrbadri.gozar.oauth2-tunnel"
old_plist="/Library/LaunchDaemons/ir.mrbadri.gozar.oauth2-tunnel.plist"
marker="gozar-google-api-tunnel"

domains=(
  daily-cloudcode-pa.googleapis.com
  cloudcode-pa.googleapis.com
  autopush-cloudcode-pa.sandbox.googleapis.com
  preprod-daily-cloudcode-pa.sandbox.googleapis.com
  aiplatform.googleapis.com
  generativelanguage.googleapis.com
  alkalimakersuiteapplets.pa.googleapis.com
  aicode.googleapis.com
  businessaicode.googleapis.com
  autopush-aicode.sandbox.googleapis.com
  preprod-aicode.sandbox.googleapis.com
  play.googleapis.com
  iamcredentials.googleapis.com
  sts.googleapis.com
  accounts.google.com
  oauth2.googleapis.com
  www.googleapis.com
  antigravity.google
  antigravity.google.com
  antigravity-cli-auto-updater-974169037036.us-central1.run.app
  antigravity-ide-auto-updater-974169037036.us-central1.run.app
  cloudshell.googleusercontent.com
  cloudworkstations.googleusercontent.com
  search.parallel.ai
)

retired_domains=(
  oauth2.mtls.googleapis.com aistudio.google.com www.gstatic.com fonts.gstatic.com
  safebrowsing.googleapis.com www.google.com ogs.google.com chat.google.com
)

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --hosts-only ) ]]; then
    printf 'usage: sudo %s [--hosts-only]\n' "$0" >&2
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    printf 'run as root: sudo %s\n' "$0" >&2
    exit 1
fi
if [ ! -x /usr/bin/python3 ]; then
    printf '/usr/bin/python3 is required\n' >&2
    exit 1
fi

backup="/etc/hosts.before-gozar-google-api-tunnel"
[[ -e "$backup" ]] || /bin/cp -p /etc/hosts "$backup"
/usr/bin/python3 -I - "$marker" "${retired_domains[*]}" "${domains[@]}" <<'PY'
import os
import stat
import sys
import tempfile

marker = "# " + sys.argv[1]
retired = set(sys.argv[2].split())
domains = sys.argv[3:]
managed = {f"127.0.0.1 {domain}" for domain in retired.union(domains)}
path = "/etc/hosts"
with open(path) as f:
    original = f.read()
    metadata = os.fstat(f.fileno())
kept = []
in_block = False
for line in original.splitlines():
    stripped = line.strip()
    if stripped == marker:
        in_block = True
        continue
    if stripped == "# gozar-oauth2-tunnel":
        in_block = True
        continue
    if in_block and stripped in managed:
        continue
    in_block = False
    kept.append(line)
while kept and kept[-1] == "":
    kept.pop()
kept.extend(["", marker, *(f"127.0.0.1 {domain}" for domain in domains)])
updated = "\n".join(kept) + "\n"
if updated != original:
    with tempfile.NamedTemporaryFile(mode="w", dir="/etc", delete=False) as f:
        temporary = f.name
        try:
            os.fchown(f.fileno(), metadata.st_uid, metadata.st_gid)
            os.fchmod(f.fileno(), stat.S_IMODE(metadata.st_mode))
            f.write(updated)
            f.flush()
            os.replace(temporary, path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
PY

printf 'Mapped %d protected Google/Antigravity hosts to 127.0.0.1\n' "${#domains[@]}"
if [[ ${1:-} == --hosts-only ]]; then exit 0; fi

/usr/bin/install -d -m 755 /usr/local/libexec
/usr/bin/install -m 755 "$root/sni-tunnel.py" "$target"

if [ -f "$old_plist" ]; then
    /bin/launchctl bootout "system/$old_label" 2>/dev/null || true
    /bin/rm -f "$old_plist"
fi

cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>$target</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>StandardOutPath</key>
    <string>/var/log/gozar-sni-tunnel.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/gozar-sni-tunnel.log</string>
</dict>
</plist>
PLIST

/usr/sbin/chown root:wheel "$plist"
/bin/chmod 644 "$plist"
/bin/launchctl bootout "system/$label" 2>/dev/null || true
/bin/launchctl bootstrap system "$plist"
/bin/launchctl kickstart -k "system/$label" 2>/dev/null || true

printf 'Installed %s\n' "$label"
printf 'Backup: %s\n' "$backup"
