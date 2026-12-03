# 🧙‍♂️ NodeWizard

A lightweight, hardened Linux VPS initialization and proxy node provisioning tool.

```text
  _   _           _     __        ___                  _ 
 | \ | | ___   __| | ___\ \      / (_)______ _ _ __ __| |
 |  \| |/ _ \ / _` |/ _ \\ \ /\ / /| |_  / _` | '__/ _` |
 | |\  | (_) | (_| |  __/ \ V  V / | |/ / (_| | | | (_| |
 |_| \_|\___/ \__,_|\___|  \_/\_/  |_/___|\__,_|_|  \__,_|
```

## Quick Start

Run directly on a fresh Debian / Ubuntu machine:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/JohnsonGond/NodeWizard/main/nodewizard.sh)"
```

Or via Git:

```bash
git clone https://github.com/JohnsonGond/NodeWizard.git
cd NodeWizard
chmod +x nodewizard.sh
./nodewizard.sh
```

## Upgrading Existing Nodes (Zero-Disruption)

For VPSes already provisioned with an earlier version of NodeWizard, upgrade cleanly without touching SSH ports/keys or rotating client UUID/Reality credentials:

```bash
nw update && nw upgrade
```

This automatically updates the script (with GitHub SHA256 verification), applies base-layer security hot-patches (Fail2ban `banaction=ufw`, `unattended-upgrades`, kernel sysctl hardening, backup permissions), and losslessly migrates your Xray configuration. Run `nw domain` once on older nodes to persist your bound domains and node alias.

## Overview

Interactive terminal menu options:

- **[1] Full Deployment**: System hardening, security setup, and proxy services.
- **[2] Inspect Status**: View current configuration, open ports, and service status.
- **[3] Security Only**: Configure maintenance user, SSH keys, port hardening, and firewall.
- **[4] Proxy Only**: Configure proxy backend and outbound routing.
- **[5] View Client Configs**: Export connection links (VLESS-Reality, Hysteria2 & VLESS-XHTTP), Clash Meta YAML, and terminal QR codes.
- **[6] IPv6 Management**: Dual-stack routing governance and outbound policy toggle.
- **[7] Upgrade & Maintenance**: Dual-track Xray core switch, old-VPS base hot-patches, domain/alias profile, access log privacy toggle, and SHA256-verified script update.
- **[8] Diagnostics & Logs**: Live node health check (outbound IPv4/IPv6, TLS cert expiry & SAN coverage, Hysteria2 UDP/port-hopping, VLESS-XHTTP TCP listener, Reality target TLS 1.3/RTT probe, real WARP tunnel check, Xray logs, and Fail2ban ban/unban).
- **[9] Multi-Protocol & ACME Certificates**: Dual-mode ACME real CA cert management (Cloudflare API DNS-01 / HTTP-01), Xray-native Hysteria2 (`443/udp`, optional Salamander obfuscation & `nftables` port hopping), and VLESS + XHTTP (`8443/tcp` Cloudflare CDN rescue channel / Reality fallback).

Global shortcuts `nw` and `nodewiz` are installed automatically:
`nw`, `nw status`, `nw link [--qr]`, `nw cert`, `nw hy2`, `nw xhttp`, `nw proto`, `nw domain`, `nw patch`, `nw test`, `nw log`, `nw ban [list|unban IP]`, `nw upgrade [classic|latest]`, `nw update`.

See [ROADMAP.md](./ROADMAP.md) for full progress tracking and upcoming releases (v2.8.0 multi-user credentials, clean uninstall, sing-box export & enhancements).

## Development (Modular Source)

Source modules live under [`src/`](./src/) and are bundled into the single-file [`nodewizard.sh`](./nodewizard.sh) for one-line deployment:

```bash
./scripts/build.sh          # Rebuild nodewizard.sh and nodewizard.sh.sha256
./tests/test_nodewizard.sh  # Verify build consistency, syntax, and unit tests
```

## Requirements

- Debian 11/12+ or Ubuntu 20.04/22.04/24.04+ (x86_64 / arm64)
- Root privileges
