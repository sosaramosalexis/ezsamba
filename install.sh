#!/usr/bin/env bash
# ezshare // local network share control terminal
set -Eeuo pipefail

readonly VERSION="2.0.0"
readonly CONFIG="/etc/samba/smb.conf"
readonly ACCESS_GROUP="sambashare"

if [[ -t 1 ]]; then
  C_GREEN=$'\033[38;5;118m'; C_DARK=$'\033[38;5;22m'
  C_AMBER=$'\033[38;5;220m'; C_RED=$'\033[38;5;196m'
  C_WHITE=$'\033[38;5;157m'; C_DIM=$'\033[38;5;71m'
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_CLEAR=$'\033[2J\033[H'
else
  C_GREEN=""; C_DARK=""; C_AMBER=""; C_RED=""
  C_WHITE=""; C_DIM=""; C_RESET=""; C_BOLD=""; C_CLEAR=""
fi

say()  { printf '%b%s%b\n' "$C_GREEN" "$*" "$C_RESET"; }
note() { printf '%b[ i ]%b %s\n' "$C_AMBER" "$C_RESET" "$*"; }
good() { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
fail() { printf '%b[ !! ]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
pause() { printf '\n'; read -r -p "  Press ENTER to return to the terminal..." _ || true; }
ask() { local prompt="$1" __var="$2" value; read -r -p "$prompt" value || return 1; printf -v "$__var" '%s' "$value"; }

draw_header() {
  printf '%b' "$C_CLEAR"
  printf '%b' "$C_GREEN"
  cat <<'EOF'
     .======================================================================.
     |  ______ ______  _____ _    _   ___  ______                           |
     | |  ____|___  / / ____| |  | | / _ \ | ___ \                          |
     | | |__     / / | (___ | |__| |/ /_\ \| |_/ /                          |
     | |  __|   / /   \___ \|  __  ||  _  ||    /                           |
     | | |     / /__  ____) | |  | || | | || |\ \                          |
     | |_|    /_____|_____/|_|  |_/\_| |_/\_| \_|                          |
     |                                                                      |
     |             S A M B A   S H A R E   C O N T R O L                   |
     '======================================================================'
EOF
  printf '%b' "$C_RESET"
  printf '  %bEZSHARE TERMINAL%b  //  VERSION %-8s  //  LOCAL NETWORK SYSTEM\n' "$C_WHITE" "$C_RESET" "$VERSION"
  printf '  ----------------------------------------------------------------------\n'
}

require_root() {
  [[ "$EUID" -eq 0 ]] || { fail "Root access required. Launch with: sudo bash install.sh"; exit 1; }
  [[ -t 0 ]] || { fail "Interactive terminal required. Download the script, then run it directly."; exit 1; }
  [[ -r /etc/os-release ]] || { fail "Cannot identify this Linux system."; exit 1; }
  . /etc/os-release
  case "${ID:-}" in
    debian|ubuntu|linuxmint|raspbian|pop) ;;
    *) note "Designed for Debian/Ubuntu systems. Your distribution: ${PRETTY_NAME:-unknown}" ;;
  esac
}

ensure_samba() {
  if ! command -v smbd >/dev/null 2>&1; then
    note "Samba is not installed. Installing required packages..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update && apt-get install -y samba || return 1
  fi
  command -v smbpasswd >/dev/null 2>&1 && command -v testparm >/dev/null 2>&1 && [[ -f "$CONFIG" ]]
}

backup_config() {
  local stamp
  stamp="$(date +%Y%m%d-%H%M%S)"
  cp -a "$CONFIG" "$CONFIG.ezshare-$stamp.bak"
  printf '%s' "$CONFIG.ezshare-$stamp.bak"
}

valid_share_name() {
  [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] &&
    [[ "$1" != "global" && "$1" != "homes" && "$1" != "printers" && "$1" != "print$" ]]
}

share_exists() {
  awk -v wanted="[$1]" '
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      if (section == wanted) found=1
    }
    END { exit !found }
  ' "$CONFIG"
}

get_share_path() {
  awk -v wanted="[$1]" '
    BEGIN { active=0 }
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      active=(section == wanted)
    }
    active && /^[[:space:]]*path[[:space:]]*=/ {
      sub(/^[^=]*=[[:space:]]*/, "")
      print; exit
    }
  ' "$CONFIG"
}

install_share_config() {
  local share="$1" path="$2" readonly="$3" backup="$4" tmp
  tmp="$(mktemp)"
  awk -v target="[$share]" '
    BEGIN { skip=0 }
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      skip=(section == target)
    }
    !skip { print }
  ' "$CONFIG" > "$tmp"

  cat >> "$tmp" <<EOF

[$share]
   comment = Managed by ezshare
   path = $path
   browseable = yes
   read only = $readonly
   guest ok = no
   valid users = @$ACCESS_GROUP
   force group = $ACCESS_GROUP
   create mask = 0660
   directory mask = 2770
   inherit permissions = yes
EOF
  install -m 0644 "$tmp" "$CONFIG"
  rm -f "$tmp"

  if ! testparm -s "$CONFIG" >/dev/null 2>&1; then
    cp -a "$backup" "$CONFIG"
    systemctl restart smbd >/dev/null 2>&1 || true
    return 1
  fi
  systemctl enable --now smbd >/dev/null 2>&1
  systemctl restart smbd
}

choose_account() {
  local username uid choice
  local -a accounts=()
  while IFS=: read -r username _ uid _; do
    if [[ "$uid" =~ ^[0-9]+$ ]] && (( uid >= 1000 && uid < 60000 )) && [[ "$username" != "nobody" ]]; then
      accounts+=("$username")
    fi
  done < <(getent passwd)

  printf '\n  %bAVAILABLE LOCAL ACCOUNTS%b\n' "$C_WHITE" "$C_RESET"
  if (("${#accounts[@]}" == 0)); then
    printf '  No regular accounts found.\n'
  else
    for choice in "${!accounts[@]}"; do
      printf '  %2d  %s\n' "$((choice + 1))" "${accounts[$choice]}"
    done
  fi
  printf '\n'
  ask "  SMB username (existing or new): " username || return 1
  [[ "$username" =~ ^[a-z_][a-z0-9_.-]*[$]?$ ]] || { fail "Invalid username."; return 1; }

  if ! id "$username" >/dev/null 2>&1; then
    ask "  Create locked, no-login Linux account '$username'? [y/N]: " choice || return 1
    [[ "$choice" =~ ^[yY]$ ]] || { note "Account creation cancelled."; return 1; }
    useradd --no-create-home --shell /usr/sbin/nologin "$username" || return 1
    good "Restricted Linux account created."
  fi
  SMB_USER="$username"
}

set_smb_password() {
  local first second
  while true; do
    read -r -s -p "  Enter SMB password: " first || return 1; printf '\n'
    read -r -s -p "  Confirm password: " second || return 1; printf '\n'
    [[ -n "$first" ]] || { fail "Password cannot be empty."; continue; }
    [[ "$first" == "$second" ]] || { fail "Passwords do not match."; continue; }
    printf '%s\n%s\n' "$first" "$first" | smbpasswd -a -s "$SMB_USER" >/dev/null || {
      unset first second; fail "Could not set the Samba password."; return 1;
    }
    unset first second
    return 0
  done
}

create_share() {
  local share path readonly_choice readonly backup existing
  draw_header
  printf '\n  %bNEW SHARE // CONFIGURATION WIZARD%b\n' "$C_WHITE" "$C_RESET"
  printf '  ----------------------------------------------------------------------\n'
  ensure_samba || { fail "Samba could not be installed or is not configured."; pause; return; }

  ask "  Share label [SharedFiles]: " share || { pause; return; }
  share="${share:-SharedFiles}"
  valid_share_name "$share" || { fail "Invalid or reserved share name."; pause; return; }

  if share_exists "$share"; then
    note "A share named '$share' already exists."
    ask "  Replace only this share definition? [y/N]: " existing || { pause; return; }
    [[ "$existing" =~ ^[yY]$ ]] || { note "No changes made."; pause; return; }
  fi

  ask "  Folder path [/srv/samba/$share]: " path || { pause; return; }
  path="${path:-/srv/samba/$share}"
  [[ "$path" == /* && "$path" != "/" && "$path" != *$'\n'* ]] || { fail "Use a valid absolute folder path (not /)."; pause; return; }

  if [[ ! -d "$path" ]]; then
    ask "  Folder does not exist. Create it? [Y/n]: " existing || { pause; return; }
    [[ "$existing" =~ ^[nN]$ ]] && { note "Cancelled."; pause; return; }
    mkdir -p -- "$path" || { fail "Could not create folder."; pause; return; }
  fi
  path="$(realpath -e -- "$path")"
  [[ -d "$path" && "$path" != "/" ]] || { fail "Invalid directory."; pause; return; }

  printf '\n  ACCESS MODE\n'
  printf '    1  Read / write\n'
  printf '    2  Read only\n'
  ask "  Select mode [1]: " readonly_choice || { pause; return; }
  readonly="no"
  [[ "$readonly_choice" == "2" ]] && readonly="yes"

  choose_account || { pause; return; }
  getent group "$ACCESS_GROUP" >/dev/null 2>&1 || groupadd "$ACCESS_GROUP"
  usermod -aG "$ACCESS_GROUP" "$SMB_USER" || { fail "Could not add user to access group."; pause; return; }
  set_smb_password || { pause; return; }

  chown root:"$ACCESS_GROUP" "$path" || { fail "Could not set folder group ownership."; pause; return; }
  chmod 2770 "$path" || { fail "Could not set folder permissions."; pause; return; }
  backup="$(backup_config)" || { fail "Could not back up Samba configuration."; pause; return; }

  if install_share_config "$share" "$path" "$readonly" "$backup"; then
    good "Share '$share' is online."
    printf '\n  %bSHARE RECORD%b\n' "$C_WHITE" "$C_RESET"
    printf '  Name       : %s\n' "$share"
    printf '  Directory  : %s\n' "$path"
    printf '  Account    : %s\n' "$SMB_USER"
    printf '  Permission : %s\n' "$([[ "$readonly" == "yes" ]] && echo "READ ONLY" || echo "READ / WRITE")"
    printf '  Backup     : %s\n' "$backup"
    printf '\n  WINDOWS    \\\\%s\\%s\n' "$(hostname -I 2>/dev/null | awk '{print $1}')" "$share"
    printf '  LINUX      smb://%s/%s\n' "$(hostname -I 2>/dev/null | awk '{print $1}')" "$share"
    note "New Linux group membership may require signing out and back in."
  else
    fail "Samba rejected the configuration. Previous config restored."
  fi
  pause
}

list_shares() {
  awk '
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      if (section !~ /^\[(global|homes|printers|print\$)\]$/) {
        name=section; gsub(/[][]/, "", name); print name
      }
    }
  ' "$CONFIG"
}

manage_shares() {
  local share path answer backup tmp idx=0
  local -a shares=()
  draw_header
  printf '\n  %bSHARE DATABASE%b\n' "$C_WHITE" "$C_RESET"
  ensure_samba || { fail "Samba is unavailable."; pause; return; }
  mapfile -t shares < <(list_shares)
  if (("${#shares[@]}" == 0)); then
    note "No custom shares are configured."
    pause; return
  fi
  printf '\n  %-4s %-22s %s\n' "ID" "SHARE" "DIRECTORY"
  printf '  ----------------------------------------------------------------------\n'
  for share in "${shares[@]}"; do
    path="$(get_share_path "$share")"
    printf '  %-4s %-22s %s\n' "$((idx + 1))" "$share" "$path"
    idx=$((idx + 1))
  done
  printf '\n'
  ask "  Enter exact share name to remove (or ENTER to cancel): " answer || { pause; return; }
  [[ -n "$answer" ]] || { note "No changes made."; pause; return; }
  share_exists "$answer" || { fail "Share not found."; pause; return; }
  case "$answer" in global|homes|printers|print\$) fail "Built-in Samba sections cannot be removed here."; pause; return ;; esac
  ask "  Remove share '$answer' from Samba? Its files will NOT be deleted. [y/N]: " answer || { pause; return; }
  [[ "$answer" =~ ^[yY]$ ]] || { note "Cancelled."; pause; return; }
  backup="$(backup_config)"
  tmp="$(mktemp)"
  awk -v target="[$share]" '
    BEGIN { skip=0 }
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      skip=(section == target)
    }
    !skip { print }
  ' "$CONFIG" > "$tmp"
  install -m 0644 "$tmp" "$CONFIG"; rm -f "$tmp"
  if testparm -s "$CONFIG" >/dev/null 2>&1; then
    systemctl restart smbd && good "Share removed. Files remain untouched."
  else
    cp -a "$backup" "$CONFIG"; fail "Invalid configuration; restored backup."
  fi
  pause
}

system_status() {
  local state ip count version
  draw_header
  printf '\n  %bSYSTEM DIAGNOSTICS%b\n' "$C_WHITE" "$C_RESET"
  if command -v smbd >/dev/null 2>&1; then
    version="$(smbd --version 2>/dev/null | awk '{print $2}')"
    state="$(systemctl is-active smbd 2>/dev/null || true)"
    [[ "$state" == "active" ]] && good "SMB daemon: ONLINE ($version)" || fail "SMB daemon: $state"
  else
    fail "Samba package: NOT INSTALLED"
  fi
  ip="$(hostname -I 2>/dev/null | xargs || true)"
  printf '  Hostname     : %s\n' "$(hostname)"
  printf '  IPv4 address : %s\n' "${ip:-not detected}"
  printf '  Access group : %s\n' "$ACCESS_GROUP"
  if [[ -f "$CONFIG" ]] && command -v testparm >/dev/null 2>&1; then
    count="$(list_shares | wc -l)"
    printf '  Shares       : %s configured\n' "$count"
    testparm -s "$CONFIG" >/dev/null 2>&1 && good "Configuration: VALID" || fail "Configuration: INVALID"
  else
    printf '  Shares       : unavailable\n'
  fi
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    note "UFW is active. Ensure your trusted LAN is allowed; ezshare does not change firewall rules."
  fi
  pause
}

show_help() {
  draw_header
  printf '\n  %bFIELD GUIDE // QUICK REFERENCE%b\n' "$C_WHITE" "$C_RESET"
  cat <<'EOF'

  CREATE A SHARE
    Pick a unique share label and an absolute directory path. You can use
    an existing mounted disk directory. ezshare never formats disks.

  ACCOUNTS
    An existing Linux user can be granted access, or ezshare can create a
    locked account with no interactive shell. A Samba password is required.

  CONNECT
    Windows : \\SERVER-IP\SHARE
    Linux   : smb://SERVER-IP/SHARE
    Use the server's LAN address and the SMB account created in the wizard.

  SECURITY
    Guest access is disabled. Shares are restricted to the sambashare group.
    No router port forwarding is needed for normal LAN access. Never expose
    SMB (TCP 445) directly to the public internet.

  CONFIGURATION
    Main file : /etc/samba/smb.conf
    Backups   : /etc/samba/smb.conf.ezshare-DATE-TIME.bak
    Validate  : testparm -s
    Service   : systemctl status smbd

  NOTE
    ezshare manages share definitions and the selected directory's top-level
    group/mode. It does not recursively change permissions of existing files.
EOF
  pause
}

main_menu() {
  local choice
  while true; do
    draw_header
    printf '\n  %bCOMMAND DECK%b\n' "$C_WHITE" "$C_RESET"
    printf '  ----------------------------------------------------------------------\n'
    printf '    %b[1]%b  CREATE NEW SHARE       //  Launch setup wizard\n' "$C_GREEN" "$C_RESET"
    printf '    %b[2]%b  MANAGE SHARES          //  Inspect or remove share entries\n' "$C_GREEN" "$C_RESET"
    printf '    %b[3]%b  SYSTEM DIAGNOSTICS     //  Samba service and network status\n' "$C_GREEN" "$C_RESET"
    printf '    %b[4]%b  FIELD GUIDE            //  Help and connection instructions\n' "$C_GREEN" "$C_RESET"
    printf '    %b[0]%b  SHUT DOWN TERMINAL     //  Exit ezshare\n' "$C_AMBER" "$C_RESET"
    printf '  ----------------------------------------------------------------------\n'
    printf '  SYSTEM: %s  |  NODE: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(hostname)"
    printf '\n'
    ask "  SELECT COMMAND > " choice || choice="0"
    case "$choice" in
      1) create_share ;;
      2) manage_shares ;;
      3) system_status ;;
      4) show_help ;;
      0) printf '\n  %bSESSION CLOSED. YOUR SHARES REMAIN ONLINE.%b\n\n' "$C_GREEN" "$C_RESET"; exit 0 ;;
      *) fail "Unknown command."; sleep 1 ;;
    esac
  done
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  printf 'ezshare %s — Interactive Samba share control terminal\nUsage: sudo bash install.sh\n' "$VERSION"
  exit 0
fi
require_root
main_menu
