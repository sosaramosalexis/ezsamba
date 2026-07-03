#!/usr/bin/env bash
set -euo pipefail

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    echo "Please run this installer as root:"
    echo "  su -"
    echo "  bash install.sh"
    echo ""
    echo "Or, if sudo is already configured:"
    echo "  curl -fsSL https://raw.githubusercontent.com/sosaramosalexis/ezshare/main/install.sh | sudo bash"
    exit 1
  fi
}

setup_share() {
  local SMB_USER SMB_PASS
  local MOUNT_PATH MOUNT_NAME DISK_NAME DISK_SEL
  local SHARE_NAME SUDO_CALLER
  local line name size mp mountpoint uuid part_mp existing_fs fstype existing_shares existing_share

  SUDO_CALLER="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"

  echo ""
  echo "============================================"
  echo "  SMB Credentials"
  echo "============================================"
  read -rp "Enter SMB username [admin]: " SMB_USER
  SMB_USER="${SMB_USER:-admin}"
  read -rsp "Enter SMB password: " SMB_PASS
  echo ""

  echo ""
  echo "============================================"
  echo "  Disk Setup"
  echo "============================================"
  read -rp "Do you want to set up a disk for the share? [y/N]: " setup_disk
  if [[ "$setup_disk" =~ ^[yY] ]]; then
    local -a disks=()
    local -a disk_sizes=()
    echo ""
    echo "Available disks:"
    while IFS= read -r line; do
      name=$(echo "$line" | awk '{print $1}')
      size=$(echo "$line" | awk '{print $2}')
      model=$(lsblk -dnlo MODEL "/dev/${name}" 2>/dev/null)
      [[ -z "$model" ]] && model="N/A"

      if lsblk -lno MOUNTPOINT "/dev/${name}" 2>/dev/null | grep -qxF '/'; then
        tag="[OS]  ← system disk, DO NOT FORMAT"
      else
        tag="[DATA]"
      fi

      echo "  $(( ${#disks[@]} + 1 ))) /dev/${name}  (${size})  ${model}  ${tag}"
      disks+=("$name")
      disk_sizes+=("$size")
    done < <(lsblk -dnlo NAME,SIZE,TYPE 2>/dev/null | awk '$3=="disk"')

    if [[ ${#disks[@]} -eq 0 ]]; then
      echo "No disks found."
    else
      read -rp "Select disk [1]: " DISK_SEL
      DISK_SEL="${DISK_SEL:-1}"
      DISK_NAME="${disks[$((DISK_SEL-1))]}"

      part_mp=$(lsblk -lno MOUNTPOINT "/dev/${DISK_NAME}" 2>/dev/null | grep -v '^$' | head -1) || true

      if [[ -n "$part_mp" ]]; then
        MOUNT_PATH="$part_mp"
        echo "Disk has mounted partitions, using mount point: $MOUNT_PATH"
        read -rp "Use this path for the share? [Y/n]: " use_mp
        if [[ "$use_mp" =~ ^[nN] ]]; then
          MOUNT_PATH=""
        fi
      fi

      if [[ -z "${MOUNT_PATH:-}" ]]; then
        existing_fs=$(blkid -s TYPE -o value "/dev/${DISK_NAME}" 2>/dev/null || echo "")
        if [[ -n "$existing_fs" ]]; then
          echo "Disk /dev/${DISK_NAME} already has a ${existing_fs} filesystem."
          read -rp "Mount it as-is without formatting? [Y/n]: " mount_asis
          if [[ ! "$mount_asis" =~ ^[nN] ]]; then
            read -rp "Enter a name for the mount point [/mnt/share]: " MOUNT_NAME
            MOUNT_NAME="${MOUNT_NAME:-share}"
            MOUNT_PATH="/mnt/${MOUNT_NAME}"
            mkdir -p "$MOUNT_PATH"
            uuid=$(blkid -s UUID -o value "/dev/${DISK_NAME}" 2>/dev/null)
            if [[ -n "$uuid" ]]; then
              echo "UUID=${uuid}  ${MOUNT_PATH}  ${existing_fs}  defaults,nofail  0  2" >> /etc/fstab
              echo "Added to /etc/fstab by UUID."
            fi
            mount "/dev/${DISK_NAME}" "$MOUNT_PATH" 2>/dev/null || echo "Mount failed. Mount manually."
          else
            read -rp "Do you want to format it as ext4? ALL DATA WILL BE LOST! [y/N]: " fmt_confirm
            if [[ "$fmt_confirm" =~ ^[yY] ]]; then
              echo "Formatting /dev/${DISK_NAME} as ext4..."
              mkfs.ext4 -F "/dev/${DISK_NAME}"
            fi
          fi
        else
          echo "Disk /dev/${DISK_NAME} has no detected filesystem."
          read -rp "Do you want to format it as ext4? [y/N]: " fmt_confirm
          if [[ "$fmt_confirm" =~ ^[yY] ]]; then
            echo "Formatting /dev/${DISK_NAME} as ext4..."
            mkfs.ext4 -F "/dev/${DISK_NAME}"
          fi
        fi

        if [[ -z "${MOUNT_PATH:-}" ]]; then
          read -rp "Enter a name for the mount point [/mnt/share]: " MOUNT_NAME
          MOUNT_NAME="${MOUNT_NAME:-share}"
          MOUNT_PATH="/mnt/${MOUNT_NAME}"
          mkdir -p "$MOUNT_PATH"
          uuid=$(blkid -s UUID -o value "/dev/${DISK_NAME}" 2>/dev/null)
          fstype="${existing_fs:-ext4}"
          if [[ -n "$uuid" ]]; then
            echo "UUID=${uuid}  ${MOUNT_PATH}  ${fstype}  defaults,nofail  0  2" >> /etc/fstab
            echo "Added to /etc/fstab by UUID."
            mount UUID="${uuid}" "$MOUNT_PATH" 2>/dev/null || mount "/dev/${DISK_NAME}" "$MOUNT_PATH" 2>/dev/null || echo "Mount failed. Mount manually."
          else
            mount "/dev/${DISK_NAME}" "$MOUNT_PATH" 2>/dev/null || echo "Mount failed. Mount manually."
          fi
        fi
      fi
    fi
  fi

  if [[ -z "${MOUNT_PATH:-}" ]]; then
    read -rp "Enter path for the share [/srv/share]: " MOUNT_PATH
    MOUNT_PATH="${MOUNT_PATH:-/srv/share}"
    mkdir -p "$MOUNT_PATH"
  fi

  echo ""
  echo "============================================"
  echo "  Samba Share"
  echo "============================================"
  read -rp "Set up a Samba share? [y/N]: " setup_samba
  if [[ "$setup_samba" =~ ^[yY] ]]; then
    if ! command -v smbd >/dev/null 2>&1; then
      echo "Installing Samba..."
      DEBIAN_FRONTEND=noninteractive apt-get install -y samba
    fi
    read -rp "Enter share name [share]: " SHARE_NAME
    SHARE_NAME="${SHARE_NAME:-share}"

    existing_shares=$(awk -v mp="$MOUNT_PATH" '
      /^\[/{ s=$0; gsub(/[][]/,"",s) }
      /^[[:space:]]*path[[:space:]]*=/ {
        p=$0; sub(/.*=[[:space:]]*/,"",p)
        if (p == mp) print s
      }
    ' /etc/samba/smb.conf 2>/dev/null)
    if [[ -n "$existing_shares" ]]; then
      echo "Existing share(s) pointing to ${MOUNT_PATH}:"
      while IFS= read -r existing_share; do
        echo "  - [${existing_share}]"
      done <<< "$existing_shares"
      read -rp "Delete these shares and recreate? [y/N]: " del_shares
      if [[ "$del_shares" =~ ^[yY] ]]; then
        while IFS= read -r existing_share; do
          sed -i "/^\[${existing_share}\]/,/^\[/{/^\[${existing_share}\]/d;/^\[/!d;}" /etc/samba/smb.conf
          echo "  Deleted [${existing_share}]"
        done <<< "$existing_shares"
      fi
    fi

    if grep -q "^\\[${SHARE_NAME}\\]" /etc/samba/smb.conf 2>/dev/null; then
      echo "Share '${SHARE_NAME}' already exists in smb.conf."
    else
      cat >> /etc/samba/smb.conf <<EOF

[${SHARE_NAME}]
  path = ${MOUNT_PATH}
  browseable = yes
  read only = no
  valid users = @sambashare
  create mask = 0775
  directory mask = 0775
  force group = sambashare
EOF
      echo "Share '${SHARE_NAME}' added to smb.conf."
    fi
    systemctl restart smbd 2>/dev/null || true
  fi

  echo ""
  echo "============================================"
  echo "  Group & Permissions"
  echo "============================================"
  read -rp "Set up sambashare group? [y/N]: " setup_group
  if [[ "$setup_group" =~ ^[yY] ]]; then
    if ! getent group sambashare >/dev/null; then
      groupadd sambashare
      echo "Created group 'sambashare'."
    fi
    local -a group_users=()
    for u in "$SUDO_CALLER"; do
      if id "$u" >/dev/null 2>&1; then
        usermod -aG sambashare "$u" 2>/dev/null || true
        group_users+=("$u")
      fi
    done
    echo "Users added to sambashare: ${group_users[*]}"
    if command -v smbpasswd >/dev/null 2>&1; then
      local smb_user smb_choice i
      echo ""
      read -rp "Set Samba password for a user? [y/N]: " setup_smb_user
      if [[ "$setup_smb_user" =~ ^[yY] ]]; then
        echo "  1) Pick from existing local users"
        echo "  2) Enter a username"
        read -rp "Choice [1]: " smb_choice
        smb_choice="${smb_choice:-1}"
        if [[ "$smb_choice" == "1" ]]; then
          local -a local_users=()
          while IFS=: read -r u _ uid _; do
            if [[ "$uid" -ge 1000 ]] && [[ "$u" != "nobody" ]]; then
              local_users+=("$u")
            fi
          done < /etc/passwd
          if [[ ${#local_users[@]} -eq 0 ]]; then
            echo "No local users found (UID >= 1000)."
            smb_user="$SUDO_CALLER"
          else
            echo "Local users:"
            for i in "${!local_users[@]}"; do
              echo "  $((i+1))) ${local_users[$i]}"
            done
            read -rp "Select user [1]: " smb_choice
            smb_choice="${smb_choice:-1}"
            smb_user="${local_users[$((smb_choice-1))]}"
          fi
        else
          read -rp "Enter username: " smb_user
        fi
        if [[ -n "$smb_user" ]]; then
          echo "Setting Samba password for ${smb_user} (matches SMB password)..."
          printf "%s\n%s" "$SMB_PASS" "$SMB_PASS" | smbpasswd -a -s "$smb_user" 2>/dev/null \
            || printf "%s\n%s" "$SMB_PASS" "$SMB_PASS" | smbpasswd -s "$smb_user" 2>/dev/null \
            || echo "  Warning: could not set Samba password. Run 'smbpasswd ${smb_user}' manually."
        fi
      fi
    fi
    chown "root:sambashare" "$MOUNT_PATH"
    chmod 2770 "$MOUNT_PATH"
  fi

  local ip_local
  ip_local="$(hostname -I 2>/dev/null | awk '{print $1}')"
  ip_local="${ip_local:-SERVER_IP}"

  echo ""
  echo "============================================"
  echo "  Setup Complete - Summary"
  echo "============================================"
  echo "SMB Username:    ${SMB_USER}"
  echo "SMB Password:    ${SMB_PASS}"
  echo "Share Path:      ${MOUNT_PATH}"
  echo "Samba Share:     \\\\${ip_local}\\${SHARE_NAME:-share}"
  echo ""
}

if [[ "${1:-}" == "--help" ]] || [[ "${1:-}" == "-h" ]]; then
  echo "ezshare — Interactive Samba share setup"
  echo ""
  echo "Usage:"
  echo "  bash install.sh"
  echo "  bash <(curl -fsSL https://raw.githubusercontent.com/sosaramosalexis/ezshare/main/install.sh)"
  exit 0
fi

require_root
setup_share
