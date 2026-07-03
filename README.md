# ezshare

Interactive Samba share setup — list disks with OS/DATA tagging, format/mount, create a Samba share, set up permissions, and assign a SMB password.

## Quick Start

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/sosaramosalexis/ezshare/main/install.sh)
```

Or with sudo:

```bash
curl -fsSL https://raw.githubusercontent.com/sosaramosalexis/ezshare/main/install.sh | sudo bash
```

## What it does

1. **Disk setup** — lists all physical disks, tags `[OS]` (system disk, protected) vs `[DATA]`. Prompts to format or mount as-is, adds to `/etc/fstab`.
2. **Samba share** — detects any existing shares pointing to the mount path and offers to delete them before creating a new one.
3. **Group & permissions** — creates `sambashare` group, adds the local user, sets `2770` permissions with sgid.
4. **SMB password** — picks from existing local users or accepts a custom username, sets password matching the SMB credentials entered.
