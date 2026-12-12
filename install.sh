#!/usr/bin/env bash
set -Eeuo pipefail

readonly APP_NAME="ezshare"
readonly CONFIG="/etc/samba/smb.conf"
readonly GROUP_NAME="sambashare"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; RESET='\033[0m'

info() { printf '%b[INFO]%b %s\n' "$BLUE" "$RESET" "$*"; }
ok()   { printf '%b[ OK ]%b %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '%b[WARN]%b %s\n' "$YELLOW" "$RESET" "$*"; }
die()  { printf '%b[ERROR]%b %s\n' "$RED" "$RESET" "$*" >&2; exit 1; }

pause() { read -r -p "Press Enter to continue..." _; }

require_root() {
  [[ "$EUID" -eq 0 ]] || die "Run with sudo: sudo bash install.sh"
  [[ -t 0 ]] || die "Interactive terminal required. Run this script directly in a terminal; do not pipe it into bash."
}

install_samba() {
  if ! command -v smbd >/dev/null 2>&1; then
    info "Installing Samba..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y samba
  fi
  command -v smbpasswd >/dev/null 2>&1 || die "smbpasswd is unavailable after Samba installation."
  command -v testparm >/dev/null 2>&1 || die "testparm is unavailable after Samba installation."
}

choose_user() {
  local -a users=()
  local entry username uid choice
  while IFS=: read -r username _ uid _; do
    if [[ "$uid" =~ ^[0-9]+$ ]] && (( uid >= 1000 && uid < 60000 )) && [[ "$username" != "nobody" ]]; then
      users+=("$username")
    fi
  done < <(getent passwd)

  printf '\n%s\n' "Local Linux accounts:"
  if (("\${#users[@]}" == 0)); then
    printf '  No regular accounts found.\n'
  else
    for entry in "\${!users[@]}"; do
      printf '  %d) %s\n' "$((entry + 1))" "\${users[$entry]}"
    done
  fi

  printf '\n'
  read -r -p "SMB username (existing account or a new name): " SMB_USER
  [[ "$SMB_USER" =~ ^[a-z_][a-z0-9_.-]*[$]?$ ]] || die "Invalid username. Use lowercase letters, numbers, dots, underscores or hyphens."
  if ! id "$SMB_USER" >/dev/null 2>&1; then
    read -r -p "Linux user '$SMB_USER' does not exist. Create a locked, no-login account? [y/N]: " create_user
    [[ "$create_user" =~ ^[yY]$ ]] || die "Choose an existing Linux user or approve creation of the new account."
    useradd --no-create-home --shell /usr/sbin/nologin "$SMB_USER" || die "Could not create Linux account."
    ok "Created local account '$SMB_USER' (no interactive login)."
  fi
}

get_password() {
  local first second
  while true; do
    read -r -s -p "Set SMB password: " first; printf '\n'
    read -r -s -p "Confirm SMB password: " second; printf '\n'
    [[ -n "$first" ]] || { warn "Password cannot be empty."; continue; }
    [[ "$first" == "$second" ]] || { warn "Passwords do not match."; continue; }
    SMB_PASS="$first"
    unset first second
    return
  done
}

configure_share() {
  local share_path share_name backup tmp existing
  printf '\n%s\n' "========================================"
  printf '%s\n' "  ezshare — Create a Samba share"
  printf '%s\n' "========================================"

  read -r -p "Share name [SharedFiles]: " SHARE_NAME
  SHARE_NAME="\${SHARE_NAME:-SharedFiles}"
  [[ "$SHARE_NAME" =~ ^[A-Za-z0-9_.-]+$ ]] || die "Invalid share name. Use letters, numbers, dots, underscores or hyphens."
  [[ "$SHARE_NAME" != "global" && "$SHARE_NAME" != "homes" && "$SHARE_NAME" != "printers" && "$SHARE_NAME" != "print$" ]] || die "That name is reserved by Samba."

  read -r -p "Absolute folder path [/srv/samba/$SHARE_NAME]: " share_path
  share_path="\${share_path:-/srv/samba/$SHARE_NAME}"
  [[ "$share_path" == /* && "$share_path" != "/" ]] || die "Enter an absolute folder path other than /."
  [[ "$share_path" != *$'\n'* ]] || die "Folder path cannot contain a newline."

  mkdir -p -- "$share_path"
  SHARE_PATH="$(realpath -e -- "$share_path")"
  [[ -d "$SHARE_PATH" && "$SHARE_PATH" != "/" ]] || die "The selected path is not a valid directory."

  if [[ ! -f "$CONFIG" ]]; then
    die "Samba configuration not found at $CONFIG."
  fi

  if grep -Eiq "^[[:space:]]*\[$(printf '%s' "$SHARE_NAME" | sed 's/[][\\.^$*+?{}|()]/\\&/g')\][[:space:]]*$" "$CONFIG"; then
    warn "A share named '$SHARE_NAME' already exists."
    read -r -p "Replace that share definition? [y/N]: " replace
    [[ "$replace" =~ ^[yY]$ ]] || die "Cancelled; existing configuration was not changed."
  fi

  get_password
  getent group "$GROUP_NAME" >/dev/null 2>&1 || groupadd "$GROUP_NAME"
  usermod -aG "$GROUP_NAME" "$SMB_USER"
  printf '%s\n%s\n' "$SMB_PASS" "$SMB_PASS" | smbpasswd -a -s "$SMB_USER" || die "Could not register the SMB password for '$SMB_USER'."
  unset SMB_PASS

  chown root:"$GROUP_NAME" "$SHARE_PATH"
  chmod 2770 "$SHARE_PATH"

  backup="$CONFIG.ezshare-$(date +%Y%m%d-%H%M%S).bak"
  cp -a "$CONFIG" "$backup"
  tmp="$(mktemp)"
  # Remove only an existing section with this exact share name, preserving all other sections.
  awk -v target="[$SHARE_NAME]" '
    BEGIN { skip=0 }
    /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
      section=$0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", section)
      skip=(section == target)
    }
    !skip { print }
  ' "$CONFIG" > "$tmp"

  cat >> "$tmp" <<EOF

[$SHARE_NAME]
   comment = Managed by ezshare
   path = $SHARE_PATH
   browseable = yes
   read only = no
   guest ok = no
   valid users = @$GROUP_NAME
   force group = $GROUP_NAME
   create mask = 0660
   directory mask = 2770
   inherit permissions = yes
EOF

  install -m 0644 "$tmp" "$CONFIG"
  rm -f "$tmp"

  if ! testparm -s "$CONFIG" >/dev/null 2>&1; then
    cp -a "$backup" "$CONFIG"
    systemctl restart smbd 2>/dev/null || true
    die "Samba rejected the new configuration. Previous config restored from $backup."
  fi

  systemctl enable --now smbd
  if systemctl is-active --quiet nmbd 2>/dev/null; then
    systemctl restart nmbd
  fi
  systemctl restart smbd

  ok "Samba share '$SHARE_NAME' created."
  ok "Configuration validated with testparm."
  printf '\n%s\n' "--------------- Share details ---------------"
  printf 'Share name:      %s\n' "$SHARE_NAME"
  printf 'Folder:          %s\n' "$SHARE_PATH"
  printf 'Linux/SMB user:  %s\n' "$SMB_USER"
  printf 'Access group:    %s\n' "$GROUP_NAME"
  printf 'Config backup:   %s\n' "$backup"
  printf 'Server address:  %s\n' "$(hostname -I 2>/dev/null | awk '{print $1}')"
  printf '\nWindows:  \\\\SERVER-IP\\%s\n' "$SHARE_NAME"
  printf 'Linux:    smb://SERVER-IP/%s\n' "$SHARE_NAME"
  printf '\n'
  warn "The user may need to sign out and back in for new Linux group membership to apply to local sessions."
  warn "Keep the SMB password private. This script never displays it."
}

show_help() {
  cat <<'EOF'
ezshare — Interactive Samba share creator

Usage:
  sudo bash install.sh

What it does:
  - Installs Samba when it is missing.
  - Creates a share directory or uses an existing mounted-disk folder.
  - Uses an existing Linux account or creates a locked no-login account.
  - Creates a Samba password and grants access through the sambashare group.
  - Backs up smb.conf, validates it, and restarts Samba.

Safety:
  - Does not format, partition, or mount disks.
  - Does not enable guest access or configure router port forwarding.
  - Existing Samba configuration is backed up before it is changed.
EOF
}

main() {
  if [[ "\${1:-}" == "-h" || "\${1:-}" == "--help" ]]; then show_help; exit 0; fi
  require_root
  [[ -r /etc/os-release ]] || die "Cannot identify this Linux distribution."
  . /etc/os-release
  case "\${ID:-}" in
    debian|ubuntu|linuxmint|raspbian) ;;
    *) warn "This script is designed for Debian/Ubuntu-based systems; proceeding may not work on this distribution." ;;
  esac
  install_samba
  choose_user
  configure_share
}

main "$@"
