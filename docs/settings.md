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
| `BIP_BIN_DIR` | `/usr/local/bin` (where the `bip` command goes) |

## Names and ports (all on 127.0.0.1 unless said)

| Variable | Default | |
|---|---|---|
| `BIP_PROJECT` | `bip-home` | Docker Compose project name |
| `BIP_PREFIX` | `bip-` | container name prefix |
| `BIP_NETWORK` | `bip-home` | Docker network shared with Immich |
| `BIP_PORT_BIPPLAY` | `8787` | BipPlay |
| `BIP_PORT_BIPPIC` | `8791` | BipPic server |
| `BIP_PORT_POCKETID` | `1411` | Pocket ID |
| `BIP_PORT_IMMICH` | `2283` | Immich |
| `BIP_PORT_PROXY` | `8780` | Caddy (Immich + BipPic paths) for Tailscale Serve |
| `BIP_TS_PORT_PLAY` / `_PHOTOS` / `_AUTH` | `443` / `8443` / `9443` | HTTPS ports on the Tailscale name |
| `BIP_LAN_PORT_PLAY` / `_PHOTOS` | `7443` / `7444` | Home Wi-Fi HTTPS ports (on the home address) |
| `BIP_LAN_IP` | detected | home address put in the certificate |
| `BIP_LAN_BIND` | the home address | address the Home Wi-Fi ports listen on |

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

`tests/render.sh` renders every apps/access combination and validates the compose file and the Caddyfile without
starting anything.
