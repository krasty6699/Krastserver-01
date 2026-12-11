# krastserver-01 — a hardened, verifiable homelab

[Español](README.md) · **English** · [Italiano](README.it.md)

The real code and configuration of my homelab: a Linux server exposed to the Internet **with no web port open**, run like a production environment. `server/` holds installed files and `scripts/` the procedures used to get there. It is not everything: whatever would help an attacker more than a reader stays out. Sensitive values have been replaced with placeholders (see below).

Portfolio with live status: **[nextkrasty.xyz/portfolio](https://nextkrasty.xyz/portfolio/)**

## What the server does

| Area | How |
|---|---|
| Services | Nextcloud (mandatory 2FA) on Apache + PHP-FPM, MariaDB and Redis, all listening on localhost only |
| Exposure | Only through Cloudflare Tunnel (outbound connection): no web port open on the router; WAF and login rate limiting |
| Administration | WireGuard VPN on the router, key-only SSH with modern cryptography, read-only access through a *forced command* |
| Encryption | LUKS-encrypted disk with remote unlock over SSH in the initramfs (Dropbear) |
| Detection | Daily AIDE, weekly rkhunter and package verification, auditd, Fail2Ban, Telegram alerts |
| Backups | Encrypted 3-2-1 BorgBackup (local USB disk + BorgBase). The off-site copy is *append-only*: the server can add, not delete. Measured 95 % deduplication, automatic monthly restore test |
| Isolation | Services sandboxed with systemd, exposure measured with `systemd-analyze security`: cloudflared and the Telegram bot 9.6 → 1.4, PHP-FPM 9.6 → 2.8, Uptime Kuma 3.1 |

Measured results: Lynis **82/100** (2026-12-07) · Mozilla Observatory **A+ (145/100)** (2026-12-07).

## Method

No change is made on the server by hand. Every intervention is a script with:

1. **pre-flight checks** (including sha256 of the expected files, against changes between check and use);
2. a timestamped **backup** and a **rollback script**;
3. **dry run** by default;
4. **checks** after the change, with **automatic rollback** if anything fails;
5. for anything that could lock me out (SSH, PAM, the tunnel): a **dead man's switch** that undoes the change after 10 minutes unless confirmed.

Everything is versioned in git with signed commits, and a script compares the repository files with the installed ones (sha256) to detect drift.

## Layout

```
server/                 INSTALLED files, at the same paths as on the server
  etc/                  systemd, Apache, sshd, auditd, AIDE, MariaDB, cron...
  usr/local/bin|sbin/   backup, alerting, watchdog, bot scripts...
  var/www/              portfolio (identical to what is served, except my name in the CV file name)
scripts/<area>/         installation and diagnostic procedures
  passi/                the longer procedures, step by step, in order
krasdebi/               the admin PC (it is attack surface too)
.githooks/pre-commit    rejects commits that contain anything that looks like a secret
```

Most files start with a header in Spanish, English and Italian; code comments are in Italian.

### Where to start reading

- [`scripts/borg-recupero/`](scripts/borg-recupero/) — I simulated ransomware against my own backups: deletion, recovery and identical hashes (in Italian)
- [`scripts/php-fpm/`](scripts/php-fpm/) — sandboxing PHP-FPM without breaking Nextcloud: a real outage, a bisection and a second attempt
- [`server/usr/local/bin/backup-completo.sh`](server/usr/local/bin/backup-completo.sh) — Borg backup with a shared lock, a smart plug and alerts
- [`server/etc/systemd/system/krasty-bot.service`](server/etc/systemd/system/krasty-bot.service) + [`50-krasty-bot.rules`](server/etc/polkit-1/rules.d/50-krasty-bot.rules) — an unprivileged bot: polkit lets it start only two units
- [`server/usr/local/sbin/krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell) — read-only SSH access with fixed verbs
- [`server/usr/local/sbin/aide-accept`](server/usr/local/sbin/aide-accept) — why the AIDE baseline is approved by hand
- [`scripts/cloudflared/passi/`](scripts/cloudflared/passi/) — hardening the most exposed process without dropping the tunnel
- [`scripts/bot/bot-token-rotate.sh`](scripts/bot/bot-token-rotate.sh) — rotating a token without it ever showing on screen or in `ps`

## How it is made

This server is my lab: I built it to learn system administration and security on something real, which my family uses every day. I choose what to build, in what order and which risks to accept, and I answer for what runs on it.

I work with an AI assistant (Claude Code) the way you would with a more experienced colleague: it writes much of the scripts and explains the reasons to me. I set the rules:

- no change without my approval: I read the dry run, launch it myself as root and check the result;
- the assistant cannot use `sudo`, and reads the server mostly through a read-only key ([`krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell));
- numbers are measured, and mistakes stay written down, in the code comments too.

## Placeholders

Values that must not be public are replaced automatically when this repository is exported:

| Placeholder | What it was |
|---|---|
| `ADMIN_WORKSTATION_IP` | LAN IP of the admin PC |
| `DROPBEAR_LAN_IP` | LAN IP of the initramfs |
| `BREAKGLASS_USER` | name of the emergency account |
| `NC_USER`, `NC_GROUP`, `NC_TEST_USER` | Nextcloud users and group |
| `SSH_PORT`, `LAN_SUBNET`, `VPN_SUBNET`, `ROUTER_LAN_IP`, `SERVER_MAC` | SSH port and network details |
| `OWNER_NAME` | my full name |
| `DISK_SERIAL` | disk serial number |
| `DISK_UUID_CRITICAL`, `DISK_UUID_FULL` | UUIDs of the backup disks |
| `TUNNEL_ID` | Cloudflare tunnel identifier |
| `RO_KEY_FINGERPRINT` | fingerprint of the read-only SSH key |

No secret is in the code: tokens, passwords and keys are read at runtime from root-only files, or arrive through systemd's `LoadCredential`. The export is blocked if it finds anything that looks like a secret.

> This is my server, not a template: the scripts contain this machine's paths and assumptions. Use them to read and compare, not to run as they are.
