# ezshare

**ezshare** is an interactive Samba share creator for Debian and Ubuntu servers. It helps you publish a folder or an already-mounted data drive on your local network without hand-editing `smb.conf`.

## Quick start

Run this directly in a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/sosaramosalexis/ezshare/main/install.sh -o ezshare.sh
sudo bash ezshare.sh
```

Or clone the repository:

```bash
git clone https://github.com/sosaramosalexis/ezshare.git
cd ezshare
sudo bash install.sh
```

## What it does

1. Installs Samba if it is not already installed.
2. Prompts for a share name and an absolute folder path. It creates the folder if needed, or uses an existing mounted folder.
3. Lets you use an existing Linux account or create a locked account with no interactive shell.
4. Creates or updates the Samba password without displaying it.
5. Adds the account to the `sambashare` group and applies group-based folder permissions.
6. Backs up `/etc/samba/smb.conf`, writes the share definition, validates it with `testparm`, and restarts Samba.

## Connect to the share

Replace `SERVER-IP` with your server's local IP address and `SHARE-NAME` with the name you entered.

- **Windows:** `\\SERVER-IP\SHARE-NAME`
- **Linux file manager:** `smb://SERVER-IP/SHARE-NAME`

Sign in with the Linux/SMB username and the SMB password configured by ezshare.

## Safety notes

- ezshare does **not** format, partition, or mount disks. If you want to share a separate drive, mount it yourself first and enter its mount path.
- Guest access is disabled. Only members of the `sambashare` group can access the share.
- The existing Samba configuration is backed up before it is changed. If validation fails, ezshare restores the previous configuration.
- No router port forwarding is needed for normal access from devices on the same local network. Do not expose SMB directly to the public internet.
- A user newly added to a Linux group may need to sign out and back in for that group membership to apply to existing local sessions.

## Requirements

- Debian, Ubuntu, or a compatible Debian-based distribution.
- Bash, systemd, and root/sudo access.
- An interactive terminal.
