# ISP Management Solution — Installer

Bootstrap installer for **ISP Management Solution** (ispdash), a web dashboard for managing MikroTik PPPoE/HotSpot networks, OLT/ONU integration, TR-069 ACS, billing and more.

This script downloads the latest package from this repository's **Releases**, unpacks the password‑protected `.rar`, runs the installer and cleans up after itself.

## Requirements

- A server running **Ubuntu** (22.04 or 24.04).
- `root` access (run with `sudo`).
- Internet access from the server.
- The **package password** for the release `.rar` (you'll be asked for it during install).

## Install

Run this on the server, as root:

```bash
curl -fsSL https://raw.githubusercontent.com/dcfiberinet/ispmansol/main/ispmansol.sh | sudo bash
```

Or download it first, then run it:

```bash
sudo bash ispmansol.sh
```

During install you'll be asked for:

1. The **package password** (to open the `.rar`).
2. **Dashboard port** (default `8000`)
3. **Local Address**
4. **Client Portal port** (default `8090`)
5. **Media Server port** (default `8096`, or `n` to skip)

A progress bar shows each stage. When it finishes it prints the address to open the dashboard.

## Options

Put any of these **before** `bash`:

| Option | What it does |
| --- | --- |
| `COMPILE=1` | Compiles the program on this server (no readable source) and turns on the machine lock, so a copied folder won't run on another machine. |
| `VERBOSE=1` | Shows every step and package message, for troubleshooting. |
| `RAR_PASSWORD=...` | Gives the package password ahead of time instead of being asked. |
| `INSTALL_ARGS="8080 /opt/ispdash ispdash"` | Advanced: pass port / folder / service name straight to the installer (skips the questions, shows detailed output). |

Example — compiled, machine‑locked install:

```bash
curl -fsSL https://raw.githubusercontent.com/dcfiberinet/ispmansol/main/ispmansol.sh | sudo COMPILE=1 bash
```

## Updating

After install, new versions are installed from the dashboard itself:
**System → Software Update** — upload the release package and it installs and restarts, keeping your data, settings and logins.

## Notes

- The installer falls back to the main Ubuntu archive / another mirror if your local mirror is mid‑sync, so a busy mirror won't stop the install.
- Your data and database are never touched by a re‑run or an update.
- Support: **DC.iNET Network and Data Solution**.
