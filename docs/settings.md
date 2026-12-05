# Settings

Give them as environment variables when installing (`BIP_<NAME>=value bash install.sh`). They are saved in
`/opt/bip-home/bip.conf`, so later `bip` commands use the same values. Setting the variable again for one `bip`
command overrides the saved value for that command.

## Answers (for `--yes`)

| Variable | Meaning |
|---|---|
| `BIP_EMAIL` | admin email |
| `BIP_TZ` | time zone, e.g. `Europe/Paris` |
| `BIP_APPS` | `bipplay`, `bippic` or `both` |
| `BIP_ACCESS` | `home`, `tailscale` or `domain` |
| `BIP_DOMAIN` | with `domain`: the photo address (or BipPlay's, if BipPic isn't installed), e.g. `photos.example.org`. Sign-in becomes `auth.<domain>`, BipPlay `play.<domain>` (change with `BIP_DOMAIN_AUTH`, `BIP_DOMAIN_PLAY`). |
| `BIP_CF_TUNNEL_TOKEN` | with `domain`: the Cloudflare tunnel token (`eyJ...`) |
| `BIP_CF_API_TOKEN` | optional: lets bip-home add the tunnel's public hostnames and DNS records (not stored) |

## Places

| Variable | Default |
|---|---|
| `BIP_HOME` | `/opt/bip-home` |
| `BIP_DATA_DIR` | `$BIP_HOME/data` |
| `BIP_PHOTOS_DIR` | `$BIP_DATA_DIR/photos` (Immich's `UPLOAD_LOCATION`) |
| `BIP_BACKUP_DIR` | `$BIP_HOME/backups` (change later: `bip config backup-dir`) |
| `BIP_BACKUP_KEEP` | `14` |
| `BIP_AUTO_UPDATE` | `weekly`: safe updates by themselves, Sundays 4:00 (after the backup, with rollback); `off`: only by hand. Later: `bip config auto-updates on\|off` |
| `BIP_BIN_DIR` | `/usr/local/bin` (where the `bip` command goes) |

## Names and ports (all on 127.0.0.1 unless said)

| Variable | Default | |
|---|---|---|
| `BIP_PROJECT` | `bip-home` | Docker Compose project name |
| `BIP_PREFIX` | `bip-` | container name prefix |
| `BIP_NETWORK` | `bip-home` | private Docker network shared with Immich (and by BipPic and BipPlay for circle invites; nothing on it is published) |
| `BIP_PORT_BIPPLAY` | `8787` | BipPlay |
| `BIP_PORT_BIPPIC` | `8791` | BipPic server |
| `BIP_PORT_POCKETID` | `1411` | Pocket ID |
| `BIP_PORT_IMMICH` | `2283` | Immich |
| `BIP_PORT_PROXY` | `8780` | Caddy (Immich + BipPic paths) for Tailscale Serve |
| `BIP_TS_PORT_PLAY` / `_PHOTOS` / `_AUTH` | `443` / `8443` / `9443` | HTTPS ports on the Tailscale name |
| `BIP_LAN_PORT_PLAY` / `_PHOTOS` | `7443` / `7444` | Home Wi-Fi HTTPS ports (on the home address) |
| `BIP_LAN_IP` | detected | home address put in the certificate |
| `BIP_LAN_BIND` | the home address | address the Home Wi-Fi ports listen on |

## Admin page (`bip web`)

| Variable | Default | |
|---|---|---|
| `BIP_WEB_PORT` | `8090` | port of the admin page |
| `BIP_WEB_BIND` | the home address | address it listens on (must be a private home-network address, or `127.0.0.1`) |
| `BIP_WEB_UID` | `10790` | user the page's container runs as (owns `$BIP_HOME/web/data`) |

## Bip box (`bip box`, [box.md](box.md))

| Variable | Default | |
|---|---|---|
| `BIP_BOX_CODE_TTL` | `259200` (72 hours) | how long the setup code works after each start of the box |
| `BIP_BOX_USER` | `bip` | the account an `ssh_key=` from `bip-box.txt` is added to |

## Back up at a friend's (`bip buddy`, [buddy.md](buddy.md))

| Variable | Default | |
|---|---|---|
| `BIP_BUDDY_DIR` | `$BIP_DATA_DIR/buddies` | where the encrypted copies you keep for friends go (best: a big disk) |
| `BIP_BUDDY_PORT` | `8460` | port of the first friend's store (127.0.0.1; on the home address for a home-network store); next friends +1. Tailscale HTTPS port: +100 (`8560`) |
| `BIP_BUDDY_UID` | `10791` | user of the store containers (owns their folders) |
| `BIP_BUDDY_UPLOAD_KBPS` | `1250` | upload limit of your copies, KiB/s (`0` = none); also `bip buddy limit` |
| `BIP_BUDDY_DOWNLOAD_KBPS` | `2500` | download limit of the weekly check, KiB/s (`0` = none) |
| `BIP_BUDDY_CHECK_DAYS` | `7` | how often a part (1/52) of your copy is read back and verified |
| `BIP_BUDDY_CLIENT_NET` | `bridge` | Docker network of the restic container (`host` in tests, to reach 127.0.0.1) |
| `BIP_DOMAIN_BACKUP` | `backup.<your domain>` | the public name of the stores, with your own domain |

Files: `/opt/bip-home/buddy/` (settings and state, the recovery kit file until you delete it),
`/opt/bip-home/secrets/buddy/` (passwords, mode 600). Logs: `/var/log/bip-home-buddy.log` (no passwords).
Images: `restic/restic:0.18.1`, `restic/rest-server:0.14.0` (pinned).

## Versions and sources

| Variable | Default |
|---|---|
| `BIP_IMMICH_RELEASE` | `v3.4.2` (release whose `docker-compose.yml` / `example.env` are used; images follow `IMMICH_VERSION=v3`) |
| `BIP_BIPPLAY_REPO` | `https://github.com/bip-apps/BipPlay.git` |
| `BIP_BIPPIC_REPO` | `https://github.com/bip-apps/BipPic.git` |
| `BIP_REPO` | `https://github.com/bip-apps/bip-home.git` |

## For tests

| Variable | Effect |
|---|---|
| `BIP_ALLOW_USER=1` | don't ask for sudo (the user must be in the `docker` group and `BIP_HOME` writable) |
| `BIP_NO_PACKAGES=1` | never install packages (fail if something is missing) |
| `BIP_NO_TAILSCALE=1` | never run `tailscale` commands (give `BIP_TS_NAME=...` to test Tailscale mode) |
| `BIP_NO_CRON=1` | don't write `/etc/cron.d/bip-home` |
| `BIP_MIN_DISK_GB` | minimum free disk for the installer (default 10) |
| `BIP_HEALTH_TIMEOUT` | seconds `bip update` waits for BipPlay to be healthy (default 600) |
| `BIP_FORCE_REBUILD=1` | `bip update` rebuilds even when the code didn't change |
| `BIP_CONFIRM_DELETE=DELETE` | with `bip uninstall --delete-data --yes` |
| `BIP_WEB_NO_SYSTEMD=1` | `bip web` starts its helper as a background process instead of a systemd service |
| `BIP_BOX_ROOT=DIR` | `bip box` reads and writes its system files (`/etc`, `/boot/firmware`, `/run/issue.d`) under `DIR` |
| `BIP_BOX_FILES="A B"` | where `bip box` looks for `bip-box.txt` (default: `/boot/firmware`, `/boot`, `/etc`) |

`tests/render.sh` renders every apps/access combination and validates the compose file and the Caddyfile without
starting anything; it also checks the circle-invite settings (one token in both env files, kept when rendering
again, added to older env files). `tests/invite.sh` runs `bip invite circle` against a fake BipPic server on
127.0.0.1 (no containers). `tests/box.sh` checks `bip box` (bip-box.txt, the setup code, the files `bip box enable`
writes) in a temporary folder; `tests/test_box.py` checks the cloud-init files in `box/` (`python -m pytest tests`).
`tests/buddy.sh` checks "Back up at a friend's" without containers (codes, kit, settings, warnings, Cloudflare
paths). `tests/buddy-e2e.sh` runs it for real in a throwaway setup (containers `biphome-test-*`, network
`biphome-test-net`, ports 18460+ on 127.0.0.1, folders `/tmp/biphome-test-e2e.*`, removed at the end; needs the
`docker` group): copy, refused deletes, other logins refused, a full store, the clean-up window, restore with the
kit. `BIP_BUDDY_TEST_MAX_BYTES` (tests only) gives a store a tiny size limit.

## Generated settings for circle invites (both apps)

Written by `bip apply` / `bip update` into `/opt/bip-home/run/*.env` (don't edit them; the token is in
`secrets/secrets.env` as `CIRCLE_INVITE_TOKEN`, made once with `openssl rand -hex 32` and never rotated or printed):

| File | Setting | Value |
|---|---|---|
| `bippic.env` | `BIPPIC_BIPPLAY_URL` | `http://<prefix>bipplay:8787` (private Docker network) |
| `bippic.env` | `BIPPIC_BIPPLAY_INVITE_TOKEN` | the shared token |
| `bipplay.env` | `BIPPLAY_INVITE_PAGE_TOKEN` | the same token |
| `bipplay.env` | `BIPPLAY_INVITE_PAGE_URL` | BipPic's family address (`BIPPIC_PUBLIC_URL`); empty while BipPic's family features are off (Home Wi-Fi only) |
| `bipplay.env` | `BIPPLAY_PUBLIC_URL` | BipPlay's address as phones reach it (already set before) |
| `bipplay.env` | `BIPPLAY_BIPPIC_URL` | `http://<prefix>bippic:8790` (private Docker network): BipPlay's "Our videos", the family's own videos from BipPic, family only. BipPic answers only with the shared token and never through a proxy; needs BipPic's family features (Tailscale or a domain), otherwise BipPlay simply shows no "Our videos" |
| both | `*_TLS_FINGERPRINT` | the Home Wi-Fi certificate (same file for both apps), empty without Home Wi-Fi |
