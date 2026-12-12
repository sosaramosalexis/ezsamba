# ezshare

<p align="center">
  <strong>YOUR NETWORK. YOUR FILES. YOUR CONTROL.</strong><br>
  <em>A Pip-Boy inspired terminal interface for building and managing Samba shares.</em>
</p>

```text
     .======================================================================.
     |  ______ ______  _____ _    _   ___  ______                           |
     | |  ____|___  / / ____| |  | | / _ \ | ___ \                          |
     | | |__     / / | (___ | |__| |/ /_\ \| |_/ /                          |
     | |  __|   / /   \___ \|  __  ||  _  ||    /                           |
     | | |     / /__  ____) | |  | || | | || |\ \                          |
     | |_|    /_____|_____/|_|  |_/_| |_|\_| \_|                          |
     |                                                                      |
     |             S A M B A   S H A R E   C O N T R O L                   |
     '======================================================================'
                    EZSHARE TERMINAL // v2.0.0
```

ezshare is an interactive Bash utility for Debian and Ubuntu servers. Instead of remembering Samba configuration syntax, use a green-on-black command terminal to create shares, inspect existing share entries, and check service health.

## Deploy

Run the installer directly in an interactive terminal:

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

> **Important:** Do not pipe the installer directly into `sudo bash`. ezshare needs an interactive terminal for its menus and password prompts.

## Terminal command deck

| Command | Function |
| --- | --- |
| **1 — Create new share** | Guided setup for a new Samba share |
| **2 — Manage shares** | List configured shares and remove a share definition |
| **3 — System diagnostics** | Check Samba service, configuration, host and LAN address |
| **4 — Field guide** | Built-in help and connection instructions |
| **0 — Exit** | Close ezshare without stopping existing shares |

## Create a share

The setup wizard walks through:

1. **Share label** — choose the network name users will see.
2. **Directory** — create a new folder or point to an existing directory, including a mounted data drive.
3. **Access mode** — read/write or read-only.
4. **Account** — use an existing Linux account or create a restricted account with no interactive shell.
5. **SMB password** — set and confirm the Samba password without echoing it to the terminal.
6. **Apply** — add the account to the `sambashare` group, configure the directory's top-level group/mode, back up Samba's configuration, validate it, and restart the service.

The manager can remove a share definition from Samba. **It never deletes the directory or the files inside it.**

## Connect from your devices

Replace `SERVER-IP` with your server's local network address and `SHARE` with the share label you created.

- **Windows:** `\\SERVER-IP\SHARE`
- **Linux file manager:** `smb://SERVER-IP/SHARE`

Authenticate using the SMB username and password configured in the wizard.

## Safety and design

- **No disk formatting.** ezshare never partitions, formats, or mounts drives. Mount a data disk yourself, then select its directory.
- **No guest shares.** Access is restricted to members of the `sambashare` group.
- **No public exposure.** Normal access from devices on the same LAN does not require router port forwarding. Never expose SMB directly to the public internet.
- **Configuration backup.** The current `/etc/samba/smb.conf` is backed up before a share definition is changed.
- **Validation first.** The generated configuration is checked with `testparm`. If validation fails, the previous configuration is restored.
- **No recursive permission rewrite.** ezshare changes the selected directory's top-level group and mode only. It does not recursively change existing files.
- **No password display.** SMB passwords are entered silently and are not printed in the completion summary.

## Requirements

- Debian, Ubuntu, or a compatible Debian-based distribution.
- Bash, systemd, and root/sudo access.
- An interactive terminal (TTY).
- Network connectivity for the initial Samba package installation, if Samba is missing.

## Manual operations

```bash
# Validate Samba configuration
sudo testparm -s

# Check the Samba service
sudo systemctl status smbd

# Show configured shares
sudo smbstatus --shares

# View the main configuration
sudo nano /etc/samba/smb.conf
```

## Project scope

ezshare manages Samba share definitions and the selected directory's top-level group/mode. It does not configure firewall rules, create VPN access, mount storage devices, or change router settings. Firewall policy and storage mounting remain under the server administrator's control.

---

<p align="center"><strong>EZSHARE // LOCAL NETWORK SHARE CONTROL</strong><br><em>Keep it local. Keep it yours.</em></p>
