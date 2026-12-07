import subprocess
import tempfile
import unittest
from pathlib import Path


CLI_DIR = Path(__file__).resolve().parents[1]
SYNC_FIXTURE = r"""
set -euo pipefail
STATE=$1
source "$2/timezone.sh"
source "$2/protection.sh"
zone_ready_after=$3
automatic_ready_after=$4
rotate_tunnel=$5
PROTECTION_MODE=guard
TUNNEL_PORT=18181
waits=0

say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$*" >&2; exit 1; }
loop_running() { return 0; }
function /usr/bin/curl {
  printf '%s\n' '{"timezone":"Europe/Amsterdam","ip":"192.0.2.1"}'
}
system_zone() {
  if (( waits >= zone_ready_after )); then
    printf '%s\n' Europe/Amsterdam
  else
    printf '%s\n' Asia/Tehran
  fi
}
automatic_zone() {
  if (( waits >= automatic_ready_after )); then
    printf '%s\n' false
  else
    printf '%s\n' true
  fi
}
set_system_zone() { [[ "$1" == Europe/Amsterdam && "$2" == false ]]; }
sleep() {
  [[ ! -e "$PROTECTION_SESSION" ]] || die 'authorized before macOS settings settled'
  waits=$((waits + 1))
  if [[ "$rotate_tunnel" == yes ]]; then
    printf '%s\n' replacement >"$TUNNEL_GENERATION"
  fi
}

sync_exit_zone
printf 'Waits: %s\n' "$waits"
"""


class TimezoneSyncTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.state = Path(temp.name)
        self.session = self.state / "protection-session"
        self.session.write_text("old authorization\n")
        (self.state / "tunnel-generation").write_text("original\n")

    def sync(self, zone_ready_after, automatic_ready_after, rotate_tunnel="no"):
        return subprocess.run(
            [
                "/bin/bash", "-c", SYNC_FIXTURE, "timezone-sync",
                str(self.state), str(CLI_DIR), str(zone_ready_after),
                str(automatic_ready_after), rotate_tunnel,
            ],
            capture_output=True, text=True, timeout=10,
        )

    def test_waits_for_zone_and_automatic_setting_before_authorizing(self):
        result = self.sync(zone_ready_after=2, automatic_ready_after=3)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines()[-1], "Waits: 3")
        self.assertEqual(
            self.session.read_text(), "original\nEurope/Amsterdam\n192.0.2.1\n"
        )
        self.assertEqual(
            (self.state / "timezone-before").read_text(), "Asia/Tehran\ntrue\n"
        )

    def test_does_not_authorize_if_automatic_mode_stays_enabled(self):
        result = self.sync(zone_ready_after=2, automatic_ready_after=100)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("macOS did not retain the VPN time zone", result.stderr)
        self.assertFalse(self.session.exists())

    def test_does_not_authorize_if_time_zone_stays_wrong(self):
        result = self.sync(zone_ready_after=100, automatic_ready_after=2)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("macOS did not retain the VPN time zone", result.stderr)
        self.assertFalse(self.session.exists())

    def test_does_not_authorize_a_tunnel_replaced_during_sync(self):
        result = self.sync(zone_ready_after=2, automatic_ready_after=3, rotate_tunnel="yes")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("the VPN tunnel changed during time zone sync", result.stderr)
        self.assertFalse(self.session.exists())
