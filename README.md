# bip-home

**Your own BipPlay and/or BipPic home server, in one command.**

[BipPlay](https://github.com/bip-apps/BipPlay) (videos for the family, with a safer kids mode) and
[BipPic](https://github.com/bip-apps/BipPic) (family photos at home, built on Immich) work best with a small server
at home. Setting one up by hand takes an hour or two of copy-pasting. bip-home does it for you: it asks four
questions, installs everything, and ends with a QR code to scan with your phone.

> **Free, open source, no warranty.** bip-home is free forever: no ads, no telemetry, no payments, no
> account with us. It is provided "as is", without warranty: it changes the computer it runs on, so read it
> first, run it at your own risk, and keep your own backups.
> [Legal notice](LEGAL.md) · [Privacy](#privacy) · [Security](SECURITY.md) · [License (MIT)](LICENSE)

## Bip OS and Bip Home Box (development)

Bip OS is the proposed appliance-oriented Linux image for a dedicated
Bip Home Box. A unique per-unit ownership claim core is under development.
See the [Bip OS architecture, enrollment and release gates](docs/bip-os.md).
No bootable Bip OS image or zero-touch setup is released yet. Use the
existing software-installation paths below for supported Linux computers.

## Phone-led setup (development preview)

The new, locally authorized installer supports both a [graphical Linux
desktop](docs/desktop-installer.md) and a [headless Linux
server](docs/headless-installer.md). Both use the same temporary encrypted QR
connection in matching development BipPlay/BipPic apps. The signed public
release and clean-machine acceptance are pending.

## Easiest way: set up in your browser

### Check before installing

Download and inspect the installer first. Run its read-only compatibility
report (no sudo, packages, files, or server changes):

\`\`\`bash
curl -fsSL -o install.sh https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh
less install.sh
bash install.sh --check
bash install.sh --web
\`\`\`

The report checks memory, free storage, potentially occupied ports and existing
Bip Home configuration. Resolve warnings before installing. Select Home Wi-Fi
to start without a domain or external account; remote access can be added later.
The installer no longer grants Docker group membership by default (that
membership is effectively administrative access).


Type **one command** on the server (the computer that will stay on):

```bash
curl -fsSL https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh | bash
```

It installs what's missing (Docker included), then prints a **QR code and a link**. Scan it with your phone (or open
the link on a computer) **on your home Wi-Fi**, and finish there, with big buttons and plain explanations:

1. choose a password for your admin page;
2. answer the four questions (your email, time zone, which apps, how phones reach the server);
3. press **Install** and watch it progress. When needed, a button appears: *Sign in to Tailscale*, *Add my passkey*;
4. at the end: the QR codes for your phones and TVs.

Afterwards the same page is your **admin page** (`http://<server address>:8090`, on your home Wi-Fi only):
status and health checks, **Invite someone** (QR code for a new adult or kid; with both apps, one QR code for photos and videos), **Connect a device**, **Backups**,
**Updates** (automatic every Sunday night, with automatic rollback; can be turned off), and **Access** (add or remove Home Wi-Fi, Tailscale, your domain).
Lost the address or the password? On the server: `bip web` (new sign-in link) or `bip web --reset-password`.
How it works and its security: [docs/web.md](docs/web.md).

Prefer the terminal? `bash install.sh --cli` asks the same four questions there, and every `bip` command below
keeps working: the page is only another way to use them.

Prefer to read a script before running it? (Good habit.)

```bash
curl -fsSL -o install.sh https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh
less install.sh
bash install.sh
```

### No terminal at all: the Bip box

Don't want to type any command? Turn a **Raspberry Pi 5** (or a mini-PC) into a **Bip box**: write Ubuntu Server
on its memory card with Raspberry Pi Imager, copy **two small files** from this repository's `box` folder onto it,
plug it into your router, and finish at **http://bip.local:8090** with a setup code you chose. Shopping list,
step by step, and troubleshooting: **[docs/box.md](docs/box.md)**.

Trying it with someone for the first time? **[docs/first-try.md](docs/first-try.md)** is a step-by-step guide for
them, plus a checklist and short questionnaire for you.

> Status: **early version (0.6)**. BipPlay setup is tested end to end. BipPic setup automates every step of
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

- **BipPlay**: a QR code. Scan it with the phone's camera and tap *Join*. For a TV, type the address and the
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
bip web                       the admin page: its address + a new one-time sign-in link
bip web --reset-password      forgot the admin page's password  (bip web off: turn the page off)
bip info                      addresses, and how to connect phones and TVs
bip pair                      a new QR code / 8-letter code for your own phone or TV (BipPlay)
bip invite                    a QR code for a new person in your circle (BipPlay, BipPic, or both)
bip invite circle --adult Sam ...one QR code for photos and videos (both apps installed)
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
bip backup [--to FOLDER]      backup now (it also runs every night); bip backup --list
bip config backup-dir FOLDER  where backups go (best: another disk)
bip buddy                     back up at a friend's (encrypted): bip buddy help, docs/buddy.md
bip uninstall [--delete-data]
```

`bip doctor` checks: free disk and memory, Docker, every service (and that BipPlay refuses requests without its
key), Immich, Pocket ID and its sign-in client, that the sign-in address is reachable from inside the server,
Tailscale (connected, publishing the right ports, valid HTTPS certificate), the Home Wi-Fi certificate (expiry,
changed home address), the Cloudflare Tunnel, and the age of the last backup. Each problem comes with *What to do*.

## Add people to your circle

```bash
bip invite                                  # asks the app (if you have both), the name, adult or kid
bip invite circle --kid Emma --age 8        # both apps: ONE QR code for photos and videos
bip invite bippic --adult Sam               # BipPic: an account for Sam
bip invite bipplay --kid Emma --age 8       # BipPlay: a kid profile for Emma (age turns on "BipPlay picks")
bip invite bipplay --adult Grandma --mode lan   # choose how their phone reaches the server
```

It prints a QR code, the link, the code and how long it works (**once**; BipPlay: 7 days, BipPic: 2 days). On the
new phone: install the app (from <https://github.com/bip-apps>, or your BipPic "for friends" page with your own
domain), open it: BipPlay **Settings > Home server > Join a circle > Scan QR code**, BipPic **Join with an invite**. BipPic: the QR code is the server's invite page, so the phone's
camera opens it (download BipPic, or "Open in BipPic"), and the app scans the same code to join; they create their
account and passkey; if BipPic says it waits for approval, approve them in BipPic > **Family**. BipPlay: if you set a parent PIN, `bip invite` asks for it
(or `--pin`).

`--mode` (default: the best you have, like `bip pair`): `lan` (their phone must be on your home Wi-Fi; the link
carries the certificate fingerprint), `tailscale` (their phone needs the Tailscale app on your Tailscale network),
`domain` (works anywhere). BipPic invites need Tailscale or a domain (passkeys).

**Kids without an email** (BipPic 0.10.0+): in BipPic, Family > Invite > Kid > **No email** shows a QR code; the kid's
phone taps **Join with an invite** and is signed in: no email, no password. Lost or new phone: Family > the kid >
Manage > **Sign in on a new phone** or **Sign out**. Keep Immich's password login on (Administration > Settings >
Authentication): kid sign-in needs it.

**Who is the admin?** The email you gave the installer is BipPic's admin: you approve new people and manage kids'
phones. To share this with the other parent, open BipPic > Family > them > Manage and set their role to **Admin**.

### Photos and videos in one QR code (circle invite)

With **both apps** installed and BipPic's family features on (Tailscale or a domain), `bip invite circle` (also the
default choice of `bip invite`, and **Photos and videos** on the admin page's *Invite someone*) makes one invite for
both: the QR code is BipPic's invite page. On the new phone: scan it with the camera, join in BipPic (**Join a
circle > Scan QR code**, account + passkey), then BipPic offers **Also join videos in BipPlay** (or step 2 on the
page), which opens BipPlay on their own profile (kids rules and `--age` for a kid). The photo part works once for
2 days, the video part once for 7 days. You can also make one in the BipPic app (admin > **Photos and videos**), or
in BipPlay (parent > **Also invite to photos**; then you approve them in BipPic > Family).

How it works: `bip invite circle` asks BipPic (as the family admin, with bip-home's Immich key) for an invite with
videos; BipPic asks BipPlay for the video half over bip-home's **private Docker network** (`http://bip-bipplay:8787`,
nothing published, never through Tailscale or Cloudflare: BipPlay refuses that call when it comes through a proxy).
The two servers share one random token (`CIRCLE_INVITE_TOKEN`, `openssl rand -hex 32`), made once and kept in
`/opt/bip-home/secrets/secrets.env`: reinstalls, `bip apply` and `bip update` keep it, and it is never printed.
A circle invite uses the addresses the servers are set up with (BipPic's family address; BipPlay's best address),
so `--mode` doesn't apply. If BipPlay can't be reached, you get a photos-only invite and a warning.
Installs from before this feature: `bip update` (or `bip apply`) adds the settings and restarts both servers.
"Home Wi-Fi only" servers: the two apps use the same certificate (ports 7443 / 7444), so both pin the same
fingerprint; links to a home IP address carry it, links to a name (Tailscale, domain) never do.

**`bip pair` or `bip invite`?** `bip pair` connects **your own** phones and TVs, with full access to everything
(the household's key). `bip invite` brings in **another person**: the app opens on their own BipPlay profile
(kids rules for a kid) or their own BipPic account (their photos, what the family shares with them).

## Updates

**They happen by themselves**: every Sunday at 4:00, after the night's backup, with every safety step below. The
admin page (Updates) shows when the last one ran and how it went, and turns it off; so does
`bip config auto-updates off` (`on` to turn it back). By hand, any time: `bip update` (see what it would do first
with `bip update --dry-run`):

1. makes a **backup** (with an Immich database dump);
2. updates bip-home itself (its new scripts are checked first; broken ones are never run);
3. **Immich**: newer **v3.x** images (a new major version is never installed automatically); if Immich doesn't
   come back healthy, it returns to the version that was running;
4. **BipPic server**, then **BipPlay server**: the running image is kept as `previous`, the new code is built and
   started, and it must answer its health check **and** a real page without logging a crash; otherwise it goes
   **back to the previous version** automatically;
5. Pocket ID, Caddy and cloudflared follow the versions pinned by bip-home.

Settings a new bip-home version adds (for example the circle-invite link between BipPic and BipPlay) are written
before step 3, and the servers whose settings changed are restarted and health-checked. Existing secrets are kept.

The YouTube engine inside BipPlay updates itself every day; you don't need `bip update` for that.

## Backups

Every night at 3:30 (and with `bip backup`), one file `bip-home-<date>.tar.gz` (the 14 newest are kept) with:
settings and secrets, BipPlay's data (profiles, history, family; not the re-downloadable caches), the Immich
database, BipPic's database, and Pocket ID's data (accounts and passkeys).

- **Put backups on another disk**: `bip config backup-dir /mnt/backup-disk/bip`. The default
  (`/opt/bip-home/backups`) is on the same disk as the server.
- **Your photos themselves are not in this file** (they can be huge): [back up at a friend's](#back-up-at-a-friends)
  copies them (encrypted) with this file, off-site. Also copy the photos folder
  (`/opt/bip-home/data/photos` unless you chose another) to another disk too, for example with
  `rsync -a /opt/bip-home/data/photos/ /mnt/backup-disk/photos/` in a nightly cron job. Immich's guide:
  <https://immich.app/docs/administration/backup-and-restore>.
- The backup file contains your secrets: keep it private (it is readable by root only).

Restoring is manual for now: [docs/restore.md](docs/restore.md).

### Back up at a friend's

**Even if your house burns, your photos are safe**, with no cloud subscription: two households with Bip boxes
keep an **encrypted** copy of each other's photos and backups. Every night (after the 3:30 backup) your box
sends what changed to your friend's box; your friend's box can't read it, and nobody can delete it through the
network (add-only). You agree on the space; a part of the copy is verified every week; warnings come in plain
words. Admin page: **Backups > Back up at a friend's**. Step by step for both friends:
**[docs/buddy.md](docs/buddy.md)**.

```bash
sudo bip buddy invite --name Sam --from Alex --quota 300   # on Alex's box: a code for Sam (QR code)
sudo bip buddy join 'bipbuddy1.…' --name Alex             # on Sam's box: use it
sudo bip buddy kit                                         # Sam: the recovery kit, to PRINT
sudo bip buddy status | backup | check | restore            # see docs/buddy.md
```

Reached through Tailscale (Alex shares the box with Sam), Alex's own domain (`backup.<domain>`), or the home
network. Built on [restic](https://restic.net) (AES-256, deduplicated) and restic's rest-server.

## Where things are

| | |
|---|---|
| `/opt/bip-home/bip.conf` | your answers and settings |
| `/opt/bip-home/secrets/` | generated keys and passwords (root only, never printed) |
| `/opt/bip-home/docker-compose.yml` | the services (generated: change settings with `bip`, not by hand) |
| `/opt/bip-home/immich/` | Immich, installed with its **official** `docker-compose.yml` and `example.env` |
| `/opt/bip-home/data/` | BipPic, Pocket ID and the photos |
| `/opt/bip-home/src/` | the public BipPlay / BipPic code the servers are built from |
| `/opt/bip-home/web/` | the admin page's own files (its password hash; [docs/web.md](docs/web.md)) |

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
- **Back up at a friend's** (only if you set it up, [docs/buddy.md](docs/buddy.md)): your box sends your photos
  and backups to the friend's box you chose, **encrypted on your box** with a password only you have (and your
  printed kit); the friend sees only its size and when it changes. If you keep a copy for a friend, you store
  their encrypted data and can't read it. The restic images come from Docker Hub.
- Secrets (BipPlay key, Immich and Pocket ID keys, database password, tunnel token, the circle-invite token
  shared by BipPic and BipPlay, the passwords of a copy at a friend's) are generated on your computer
  with `openssl`, stored in `/opt/bip-home/secrets` (mode 600), and never printed by `bip` (except `bip password`,
  which you ask for).

## Security

- **Services** listen on `127.0.0.1` (see Privacy); the apps check their own keys and passkeys.
- **The admin page** (`bip web`, port 8090) listens **only on your home-network address**: never on all
  interfaces, never on Tailscale, never through your domain. Nothing is opened on your router. First sign-in is a
  one-time link printed on the server (24 hours, works once); then your own admin password, stored as a salted
  **scrypt** hash. Sessions use an HttpOnly, SameSite=Strict cookie; every change needs a CSRF token and a
  same-origin request; sign-in attempts are rate-limited; BipPic's password is shown only after typing the admin
  password again. The page is plain HTTP on your home network (a self-signed HTTPS certificate would scare
  people with browser warnings): use it on a Wi-Fi you trust, and choose a password you don't use elsewhere.
- **What the page can do is what `bip` can do.** bip-home needs administrator rights (Docker, Tailscale,
  backups), so the page can, through bip, change your server. To keep that small: the page runs in a container
  **without the Docker socket** (read-only, no Linux capabilities, unprivileged user, 128 MB), and asks a tiny
  helper on the server (`bip-home-web` service) to run **one of a fixed list of `bip` commands**, with every
  argument checked, never through a shell. Someone who gets your admin password on your Wi-Fi can do what those
  commands do (for example remove an access, or update), not run arbitrary programs. Details:
  [docs/web.md](docs/web.md). Don't want it? `bip web off`.

## Troubleshooting

| Problem | Try |
|---|---|
| Anything | `bip doctor` (or Status > Check everything on the admin page) |
| A Bip box (Raspberry Pi / mini-PC) | [docs/box.md](docs/box.md#troubleshooting) |
| The admin page doesn't open | Same Wi-Fi as the server? On the server: `bip web` (it also restarts the page; the home address may have changed). |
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
(AGPL-3.0), Pocket ID (BSD-2-Clause), Caddy (Apache-2.0), cloudflared (Apache-2.0), restic and rest-server (BSD-2-Clause, for Back up at a friend's) and Tailscale, each under its own
license, from their official sources.

No warranty, trademarks and your responsibility: [LEGAL.md](LEGAL.md). Security problems: please report them
privately, see [SECURITY.md](SECURITY.md). Questions and bugs: [GitHub Issues](https://github.com/bip-apps/bip-home/issues).
