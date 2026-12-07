# shellcheck shell=bash
PROTECTION_FILE="$STATE/protection.json"
PROTECTION_SESSION="$STATE/protection-session"
TUNNEL_GENERATION="$STATE/tunnel-generation"
GUARDED_DISCONNECT="$STATE/guarded-disconnect"
ORIGINAL_ZONE="$STATE/timezone-before"
ROUTER_CONFIG_HASH="$STATE/router.connection.applied"

protection_mode() {
  PROTECTION_MODE=off
  if [[ -f "$PROTECTION_FILE" ]]; then
    PROTECTION_MODE=$(conf protection-mode) || PROTECTION_MODE=guard
  fi
}

system_proxy_points_to_router() {
  /usr/sbin/scutil --proxy | awk -v port="$SOCKS_PORT" '
    $1 == "SOCKSEnable" { enabled = $3 }
    $1 == "SOCKSProxy" { address = $3 }
    $1 == "SOCKSPort" { active_port = $3 }
    END { exit !(enabled == 1 && address == "127.0.0.1" && active_port == port) }
  '
}

write_private_file() {
  local path=$1 temporary
  shift
  temporary=$(mktemp "$path.XXXXXX") || return
  if ! printf '%s\n' "$@" >"$temporary" || ! mv -f "$temporary" "$path"; then
    rm -f "$temporary"
    return 1
  fi
}

new_tunnel_generation() {
  local generation
  generation=$(/usr/bin/uuidgen) || return
  write_private_file "$TUNNEL_GENERATION" "$generation"
}

restore_zone() {
  rm -f "$PROTECTION_SESSION"
  if [[ -f "$ORIGINAL_ZONE" ]]; then
    local previous automatic current= attempt
    { IFS= read -r previous && IFS= read -r automatic; } <"$ORIGINAL_ZONE" || die 'saved time zone settings could not be read'
    if [[ $(system_zone) != "$previous" || $(automatic_zone) != "$automatic" ]]; then
      set_system_zone "$previous" "$automatic" || die 'could not restore the time zone — retry: vpn timezone restore'
    fi
    [[ $(automatic_zone) == "$automatic" ]] || die 'could not verify the restored time zone settings'
    for ((attempt = 0; attempt < 25; attempt++)); do
      if current=$(system_zone) && valid_zone "$current"; then break; fi
      sleep 0.2
    done
    if [[ "$automatic" == false && "$current" != "$previous" ]]; then die 'could not verify the restored time zone'; fi
    if [[ -z "$current" ]]; then
      say 'automatic time zone restored; macOS is resolving the current zone'
      return 0
    fi
    rm -f "$ORIGINAL_ZONE"
    say "time zone restored: $current"
  fi
}

sync_exit_zone() {
  local generation response zone ip previous automatic attempt=0
  # Do not clear protection-session up front. The final write below is atomic,
  # so a sync that fails (ipinfo timed out, tunnel flapped again) leaves the
  # previous session in place: vpn-router keeps rejecting it for the new
  # generation rather than losing the file, and the next attempt replaces it.
  loop_running || die 'the VPN tunnel is not running'
  generation=$(cat "$TUNNEL_GENERATION") || die 'restart the VPN to start an identified tunnel'
  response=$(/usr/bin/curl -qfsS --noproxy '' --socks5-hostname "127.0.0.1:$TUNNEL_PORT" --max-time 8 https://ipinfo.io/json) ||
    die 'could not determine the VPN time zone — retry: vpn timezone sync'
  zone=$(/usr/bin/plutil -extract timezone raw -o - - <<<"$response") || die 'the VPN exit did not report a time zone'
  ip=$(/usr/bin/plutil -extract ip raw -o - - <<<"$response") || die 'the VPN exit did not report its IP'
  valid_zone "$zone" && [[ "$ip" =~ ^[a-fA-F0-9:.]+$ ]] || die 'the exit returned an invalid time zone or IP'
  previous=$(system_zone) && automatic=$(automatic_zone) || die 'could not read macOS time zone settings'
  if [[ "$previous" != "$zone" || "$automatic" == true ]]; then
    if [[ ! -f "$ORIGINAL_ZONE" ]]; then
      write_private_file "$ORIGINAL_ZONE" "$previous" "$automatic" || die 'could not save the previous time zone'
    fi
    set_system_zone "$zone" false || die 'macOS refused the time zone change — retry: vpn timezone sync'
  fi
  # systemsetup can return before macOS exposes the new time zone and preference.
  until [[ $(system_zone) == "$zone" && $(automatic_zone) == false ]]; do
    (( attempt < 25 )) || die 'macOS did not retain the VPN time zone'
    sleep 0.2
    attempt=$((attempt + 1))
  done
  [[ $(cat "$TUNNEL_GENERATION" 2>/dev/null) == "$generation" ]] || die 'the VPN tunnel changed during time zone sync'
  if [[ "$PROTECTION_MODE" == guard ]]; then
    write_private_file "$PROTECTION_SESSION" "$generation" "$zone" "$ip" || die 'could not authorize protected connections'
  fi
  say "VPN time zone: $zone"
}

reload_protection() {
  local token attempt
  for ((attempt = 0; attempt < 10; attempt++)); do
    if token=$(cat "$STATE/router.token" 2>/dev/null) && [[ "$token" =~ ^[a-fA-F0-9]{64}$ ]] &&
       printf 'header = "Authorization: Bearer %s"\n' "$token" |
         /usr/bin/curl -qfsS --config - --noproxy '*' --max-time 1 --request POST \
           "http://127.0.0.1:$CONTROL_PORT/v1/reload" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.1
  done
  die 'could not reload kill switch policy in the router'
}

cmd_protection() {
  local action=${1:-show}
  [[ $# == 0 ]] || shift
  case "$action" in
    show) conf protection ;;
    set)
      if [[ $# -gt 1 && "$ROUTER_ENABLED" != 1 ]]; then die 'enable router mode before protecting domains'; fi
      conf protection-set "$@" >/dev/null
      rm -f "$PROTECTION_SESSION"
      protection_mode
      if [[ "$PROTECTION_MODE" == guard ]]; then
        if ! loop_running; then touch "$GUARDED_DISCONNECT"; fi
        start_router
        reload_protection
        proxy_on
      elif ! loop_running && [[ -f "$GUARDED_DISCONNECT" ]]; then
        cmd_down
      fi
      if [[ "$PROTECTION_MODE" == off ]]; then
        restore_zone
      elif loop_running; then
        sync_exit_zone
      fi ;;
    *) die 'usage: vpn protection show | vpn protection set <true|false> [DOMAIN …]' ;;
  esac
}

cmd_protected_run() {
  [[ $# -gt 0 ]] || die 'usage: vpn protected-run COMMAND [ARG …]'
  protection_mode
  [[ "$PROTECTION_MODE" == guard && "$ROUTER_ENABLED" == 1 ]] || die 'enable the kill switch before running a protected command'
  local port proxy profile
  port=$(/usr/bin/plutil -extract guarded_proxy_port raw -o - "$STATE/router.json" 2>/dev/null) ||
    die 'the guarded proxy is not running'
  [[ "$port" =~ ^[0-9]{1,5}$ ]] && (( port >= 1024 && port <= 65535 )) &&
    [[ "$port" != "$SOCKS_PORT" && "$port" != "$TUNNEL_PORT" && "$port" != "$CONTROL_PORT" ]] ||
    die 'the guarded proxy did not report a valid port'
  proxy="http://127.0.0.1:$port"
  # External traffic must use the guarded CONNECT proxy. Localhost stays direct
  # so editor hooks and local MCP servers keep working inside the sandbox.
  profile="(version 1) (allow default) (deny network*) (allow network-outbound (remote ip \"localhost:*\")) (allow network-inbound (local ip \"localhost:*\")) (allow network-outbound (remote unix-socket))"
  local no_proxy="localhost,127.0.0.1,::1"
  exec /usr/bin/env HTTP_PROXY="$proxy" HTTPS_PROXY="$proxy" ALL_PROXY="$proxy" NO_PROXY="$no_proxy" \
    http_proxy="$proxy" https_proxy="$proxy" all_proxy="$proxy" no_proxy="$no_proxy" \
    /usr/bin/sandbox-exec -p "$profile" "$@"
}
