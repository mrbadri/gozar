system_zone() {
  local path
  path=$(/usr/bin/readlink /etc/localtime) || return
  printf '%s\n' "${path#*/zoneinfo/}"
}

valid_zone() {
  [[ "$1" =~ ^[[:alnum:]_+-]+(/[[:alnum:]_+-]+)*$ && -f "/usr/share/zoneinfo/$1" ]]
}

automatic_zone() {
  case $(/usr/bin/defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null || printf '0') in
    0) printf 'false\n' ;;
    1) printf 'true\n' ;;
    *) return 1 ;;
  esac
}

set_system_zone() {
  valid_zone "$1" && [[ "$2" == true || "$2" == false ]] || return 1
  # A reconnect or guard sync runs this in the background: never let it sit on
  # a macOS admin dialog. Use a valid sudo timestamp when there is one and only
  # fall back to the prompted osascript path.
  if /usr/bin/sudo -n /usr/sbin/systemsetup -settimezone "$1" >/dev/null 2>&1; then
    /usr/bin/sudo -n /usr/bin/defaults write /Library/Preferences/com.apple.timezone.auto Active -bool "$2" >/dev/null 2>&1 || return 1
    return 0
  fi
  /usr/bin/osascript - "$1" "$2" <<'APPLESCRIPT'
on run argv
    set zoneName to item 1 of argv
    set automaticMode to item 2 of argv
    set preference to "/usr/bin/defaults write /Library/Preferences/com.apple.timezone.auto Active -bool "
    do shell script preference & "false && /usr/sbin/systemsetup -settimezone " & quoted form of zoneName & " && " & preference & quoted form of automaticMode with administrator privileges
end run
APPLESCRIPT
}
