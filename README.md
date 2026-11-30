# bip-home

**Your own BipPlay and/or BipPic home server, in one command.**

[BipPlay](https://github.com/bip-apps/BipPlay) (videos for the family, with a safer kids mode) and
[BipPic](https://github.com/bip-apps/BipPic) (family photos at home, built on Immich) work best with a small server
at home. Setting one up by hand takes an hour or two of copy-pasting. bip-home does it for you: it asks four
questions, installs everything, and ends with a QR code to scan with your phone.

```bash
curl -fsSL https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh | bash
```

Prefer to read a script before running it? (Good habit.)

```bash
curl -fsSL -o install.sh https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh
less install.sh
bash install.sh
```

> Status: **early version (0.1)**. BipPlay setup is tested end to end. BipPic setup automates every step of
> BipPic's manual guide, but has not yet run end to end on a fresh machine (see [Limits](#honest-limits)).

---

## What you need

| | |
|---|---|
| A computer that stays on | Any 64-bit Linux computer: an old PC or laptop, a mini-PC, a Raspberry Pi 5. **Ubuntu 22.04+ or Debian 12+** (others may work if Docker, git, curl, openssl and python3 are installed). |
| Memory | BipPlay: 4 GB (8 GB better). BipPic: 8 GB (Immich recognises faces). Both: 8 GB+. |
| Disk | BipPlay: 50 GB free. BipPic: room for all your photos and videos + 20%. |
| Internet | Your normal home connection. **Nothing is opened on your router.** |

The installer installs what's missing (Docker from get.docker.com, git, curl, openssl, python3, qrencode).
It needs administrator rights (it asks for your password with `sudo`).

## The four questions

1. **Your email**: it becomes your admin account (BipPic / Immich / passkeys). It's never sent anywhere.
2. **Your time zone**: for kids' bedtime, the night downloads, and photo dates. The computer's own is proposed.
3. **Which apps**: BipPlay, BipPic, or both.
4. **How your phones and TVs reach the server** (you can add another way later, without reinstalling):

| Choice | What it is | Good | Less good |
|---|---|---|---|
| **1. Home Wi-Fi only** | HTTPS on your home network, with a certificate made by the installer. | Nothing to set up, no account anywhere. | Only works at home. The apps must "pin" the server's certificate: needs **BipPlay 0.20.0+ and BipPic 0.6.0+** (they scan the installer's QR code and trust exactly that certificate). BipPic: password sign-in only; no passkeys or family invites. |
| **2. Tailscale** (recommended) | A private network between *your own* devices, at home and away. Free for families. | Works everywhere, real HTTPS certificates, nothing public, **passkeys** and family invites work. | Every phone/TV needs the Tailscale app, signed in to your account. |
| **3. Your own domain** | e.g. `photos.smithfamily.net`, through a free Cloudflare Tunnel. | Works everywhere, without an extra app; easiest for sharing with family; **passkeys** work. | You need a domain (~10 €/year) on Cloudflare. Your server gets a public address (still nothing opened on your router; BipPlay keeps its own secret key). Cloudflare's terms limit video streaming on its free plan: for BipPlay prefer Tailscale. |

Then everything is automatic. The end screen shows:

- **BipPlay**: a QR code. Scan it with the phone's camera and tap *Connect*. For a TV, type the address and the
  8-letter code shown under it. (`bip pair` makes a new code for each device.)
- **BipPic**: the address to type in the app, and how to sign in (your passkey, or your email + password in
  home-only mode: `bip password`).

### Unattended install (scripts, tests)

```bash
BIP_EMAIL=you@example.org BIP_TZ=Europe/Paris BIP_APPS=both BIP_ACCESS=tailscale bash install.sh --yes
```

`BIP_APPS`: `bipplay`, `bippic` or `both`. `BIP_ACCESS`: `home`, `tailscale` or `domain` (with `BIP_DOMAIN=photos.example.org`
and `BIP_CF_TUNNEL_TOKEN=...`, optionally `BIP_CF_API_TOKEN=...`). Other settings (folders, ports, names) are in
[docs/settings.md](docs/settings.md).

## Every day: the `bip` command

```
bip info                      addresses, and how to connect phones and TVs
bip pair                      a new QR code / 8-letter code for your own phone or TV (BipPlay)
bip invite                    a QR code for a new person in your circle (BipPlay or BipPic)
bip invite bipplay --kid Emma --age 8      ...for a kid, with their own BipPlay profile
bip passkey                   a new link to add your passkey (BipPic)
bip doctor                    checks everything and explains problems in plain words
bip status | bip logs [name]  what's running / recent logs
bip access list               how devices reach the server
bip access add tailscale      add Tailscale
bip access add domain photos.example.org    add your own domain
bip access add lan            add Home Wi-Fi
bip access remove <mode>
bip update [--dry-run]        safe update
bip backup [--to FOLDER]      backup now (it also runs every night)
bip config backup-dir FOLDER  where backups go (best: another disk)
bip uninstall [--delete-data]
```

`bip doctor` checks: free disk and memory, Docker, every service (and that BipPlay refuses requests without its
key), Immich, Pocket ID and its sign-in client, that the sign-in address is reachable from inside the server,
Tailscale (connected, publishing the right ports, valid HTTPS certificate), the Home Wi-Fi certificate (expiry,
changed home address), the Cloudflare Tunnel, and the age of the last backup. Each problem comes with *What to do*.

## Add people to your circle

```bash
bip invite                                  # asks the app (if you have both), the name, adult or kid
bip invite bippic --adult Sam               # BipPic: an account for Sam
bip invite bipplay --kid Emma --age 8       # BipPlay: a kid profile for Emma (age turns on "BipPlay picks")
bip invite bipplay --adult Grandma --mode lan   # choose how their phone reaches the server
```

It prints a QR code, the link, the code and how long it works (**once**; BipPlay: 7 days, BipPic: 2 days). On the
new phone: install the app (from <https://github.com/bip-apps>, or your BipPic "for friends" page with your own
domain), open it, **Join a circle > Scan QR code**. BipPic: the QR code is the server's invite page, so the phone's
camera opens it (download BipPic, or "Open in BipPic"), and the app scans the same code to join; they create their
account and passkey; if BipPic says it waits for approval, approve them in BipPic > **Family**. BipPlay: if you set a parent PIN, `bip invite` asks for it
(or `--pin`).

`--mode` (default: the best you have, like `bip pair`): `lan` (their phone must be on your home Wi-Fi; the link
carries the certificate fingerprint), `tailscale` (their phone needs the Tailscale app on your Tailscale network),
`domain` (works anywhere). BipPic invites need Tailscale or a domain (passkeys).

**`bip pair` or `bip invite`?** `bip pair` connects **your own** phones and TVs, with full access to everything
(the household's key). `bip invite` brings in **another person**: the app opens on their own BipPlay profile
(kids rules for a kid) or their own BipPic account (their photos, what the family shares with them).

## Updates

`bip update` (see what it would do first with `bip update --dry-run`):

1. makes a **backup** (with an Immich database dump);
2. updates bip-home itself;
3. **Immich**: newer **v3.x** images (a new major version is never installed automatically); if Immich doesn't
   come back healthy, it returns to the version that was running;
4. **BipPic server**, then **BipPlay server**: the running image is kept as `previous`, the new code is built and
   started, and if the health check fails it goes **back to the previous version** automatically;
5. Pocket ID, Caddy and cloudflared follow the versions pinned by bip-home.

The YouTube engine inside BipPlay updates itself every day; you don't need `bip update` for that.

## Backups

Every night at 3:30 (and with `bip backup`), one file `bip-home-<date>.tar.gz` (the 14 newest are kept) with:
settings and secrets, BipPlay's data (profiles, history, family; not the re-downloadable caches), the Immich
database, BipPic's database, and Pocket ID's data (accounts and passkeys).

- **Put backups on another disk**: `bip config backup-dir /mnt/backup-disk/bip`. The default
  (`/opt/bip-home/backups`) is on the same disk as the server.
- **Your photos themselves are not in this file** (they can be huge). Copy the photos folder
  (`/opt/bip-home/data/photos` unless you chose another) to another disk too, for example with
  `rsync -a /opt/bip-home/data/photos/ /mnt/backup-disk/photos/` in a nightly cron job. Immich's guide:
  <https://immich.app/docs/administration/backup-and-restore>.
- The backup file contains your secrets: keep it private (it is readable by root only).

Restoring is manual for now: [docs/restore.md](docs/restore.md).

## Where things are

| | |
|---|---|
| `/opt/bip-home/bip.conf` | your answers and settings |
| `/opt/bip-home/secrets/` | generated keys and passwords (root only, never printed) |
| `/opt/bip-home/docker-compose.yml` | the services (generated: change settings with `bip`, not by hand) |
| `/opt/bip-home/immich/` | Immich, installed with its **official** `docker-compose.yml` and `example.env` |
| `/opt/bip-home/data/` | BipPic, Pocket ID and the photos |
| `/opt/bip-home/src/` | the public BipPlay / BipPic code the servers are built from |

Use another place with `BIP_HOME=/srv/bip` (and `BIP_PHOTOS_DIR=/mnt/big-disk/photos` for the photos) when installing.

## Uninstall

```bash
bip uninstall                 # stops and removes the services; keeps your data and settings
bip uninstall --delete-data   # also deletes everything in /opt/bip-home (asks you to type DELETE)
```

## Privacy

- Everything runs on your computer. bip-home has **no telemetry**, no accounts, no analytics.
- Services listen on `127.0.0.1` only, except the Home Wi-Fi HTTPS ports (7443 / 7444) when you chose Home Wi-Fi.
  Nothing is opened on your router.
- The installer talks to: GitHub (bip-home, BipPlay, BipPic and Immich's files; the BipPic app for invites),
  Docker Hub / GitHub's registry (images), get.docker.com and tailscale.com (only if those need installing), and
  Cloudflare (only with your own domain). The servers then talk to YouTube (BipPlay), the Python package index
  (BipPlay's daily YouTube-engine update) and map tiles (BipPic TV maps).
- Secrets (BipPlay key, Immich and Pocket ID keys, database password, tunnel token) are generated on your computer
  with `openssl`, stored in `/opt/bip-home/secrets` (mode 600), and never printed by `bip` (except `bip password`,
  which you ask for).

## Troubleshooting

| Problem | Try |
|---|---|
| Anything | `bip doctor` |
| The phone can't reach the server | Tailscale on: is the Tailscale app on and signed in to the same account? Home Wi-Fi: same network, and BipPlay 0.20.0+ / BipPic 0.6.0+. |
| `tailscale serve failed` | Tailscale admin page > **DNS**: turn on **MagicDNS** and **HTTPS Certificates**, then `bip apply`. |
| "Sign in with passkey" fails | `bip doctor` (sign-in address reachable?). You added your passkey? `bip passkey` gives a new link. |
| Your own domain shows an error page | Cloudflare > Tunnels: the tunnel is *Healthy*, and the public hostnames are exactly the ones printed by `bip access list` (service type HTTP). |
| BipPlay videos fail | Wait a day (the YouTube engine updates daily) or `docker restart bip-bipplay`. |
| An Immich is already installed | bip-home doesn't adopt an existing Immich yet: install BipPlay only, or follow BipPic's `server/SETUP.md`. |

## Honest limits

- **Home Wi-Fi only** works with BipPlay 0.20.0+ and BipPic 0.6.0+: the pairing QR code (BipPlay) or the connect QR code
  (BipPic) carries the certificate's fingerprint, and the apps trust exactly that certificate. Spec:
  [docs/home-wifi-pinning.md](docs/home-wifi-pinning.md).
- **Passkeys need a real name with a trusted certificate** (Tailscale or your domain). In home-only mode BipPic uses
  Immich's email + password sign-in, and family invites are off until you add Tailscale or a domain.
- **Adding your first passkey is a browser step**: bip-home creates your Pocket ID admin account and prints a
  one-time link; you open it and click *Add Passkey* (Pocket ID requires that a person does this).
- **Changing BipPic's sign-in address** (e.g. adding a domain after Tailscale) means everyone adds their passkey again.
- **Domain mode without a Cloudflare API token**: you add 2-3 public hostnames in Cloudflare by hand (bip-home prints
  them). With an API token it does it for you.
- **BipPic end-to-end on a fresh machine has not been run yet**; every Immich and Pocket ID call was checked against
  their source (Immich v3.4.2, Pocket ID v2.19.3) and the Pocket ID part was run against a real Pocket ID.
- Images are built from the public repositories on your computer (first install: 5-15 minutes). Ready-made images
  are planned.
- Immich rollback after a database upgrade may not work: that's why `bip update` dumps the database first.

## License

bip-home is MIT-licensed (see [LICENSE](LICENSE)). It installs BipPlay (GPL-3.0), BipPic (AGPL-3.0), Immich
(AGPL-3.0), Pocket ID (BSD-2-Clause), Caddy (Apache-2.0), cloudflared (Apache-2.0) and Tailscale, each under its own
license, from their official sources.
