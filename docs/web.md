# The admin page (`bip web`)

A page in your browser to set up bip-home and look after it, for people who'd rather not type commands. It is
only another way to run the `bip` command: everything it does, `bip` does too, with the same code.

## Using it

- **First time (legacy trusted-LAN mode)**: the installer (`bash install.sh --web`) prints a QR code and a one-time
  link like `http://192.168.1.20:8090/setup?token=...`. Open it on a phone or computer **on your home Wi-Fi**.
  You choose a password for the page, answer the four questions, press **Install**, and follow the buttons that
  appear (*Sign in to Tailscale*, *Add my passkey*, the Cloudflare addresses if you use your own domain).
- **Bip box** ([box.md](box.md)): no screen and no terminal. The box arms the **setup code** written in
  `bip-box.txt` on its boot drive (or makes one and writes it there): open `http://bip.local:8090` and type it.
- **Afterwards**: `http://<server's home address>:8090` (also `http://<server name>.local:8090` when the server
  runs avahi, as most Ubuntu desktops do). Tabs: Status, Invite someone, Connect a device, Backups, Updates,
  Access, Settings.
- **On the server**:

| | |
|---|---|
| `bip web` | starts the page if needed, prints its address and a new one-time sign-in link (24 hours) |
| `bip web --reset-password` | forgot the password: removes it, signs everyone out, prints a link to choose a new one |
| `bip web off` | stops the page and its helper (`bip web` turns it on again) |

## A screen on your PC, not on the server

The admin interface is a web application; a desktop session is not required on the server.

- **Linux PC with a screen:** download the installer from the official project page, inspect it, then run
  `bash install.sh --local-web`. Open its one-time link in the browser on that PC. The page binds to
  127.0.0.1, not the home network. The app services still use their selected connection modes.
- **Headless Linux server:** same option, from a normal authenticated SSH session. If SSH is already
  set up, open a second terminal on the user's PC and use
  `ssh -N -L 127.0.0.1:8090:127.0.0.1:8090 USER@SERVER` (replace USER and SERVER; use the actual admin
  port if it differs). Open the printed loopback link in a browser on that PC. SSH encrypts the connection.
  Do not expose SSH publicly just for this purpose.
- **Switching an existing installation:** `sudo bip web --local-only` makes this mode persistent,
  including after refresh and updates. It may recreate the admin container and sign out sessions; do not
  switch while an install or another admin job is active. `sudo bip web --trusted-lan` explicitly restores
  the legacy LAN binding. LAN HTTP does not protect passwords from network observers.
- **Preconfigured Bip box:** a no-terminal phone setup is the intended consumer experience. The existing
  setup-code page is legacy LAN HTTP: it is not the final secure consumer onboarding flow. A trusted
  encrypted bootstrap for phones is a release prerequisite, not solved by this UI change.

The browser wizard shows measured memory and free space before app selection, recommends local-only
app access, suggests the browser time zone, and requires an explicit Install confirmation.
Technical details remain accessible; dashboard tiles lead to existing working admin features.

## How it works

```
 phone / computer on your Wi-Fi
        |  http://<home address>:8090   (published on the home address only)
        v
 +---------------------------+         Unix socket          +--------------------------------+
 | bip-admin container       |  ------------------------->  | bip-home-web service (host)    |
 | web/app/server.py         |   {"op":"start",             | web/runner.py, as root         |
 | Python standard library   |    "action":"invite",        | fixed list of actions ->       |
 | no Docker socket,         |    "args":{...}}             | /opt/bip-home/app/bin/bip ...  |
 | no settings, no secrets   |  <-------------------------  | (argument list, never a shell) |
 +---------------------------+   output, "::bip::" lines    +--------------------------------+
```

- **The page** (`web/app/`) is a static page plus a small JSON API, served by Python's standard library in a
  container built on your computer (`python:3.13-alpine` + `qrencode` for the QR codes, about 70 MB on disk, about
  15 MB of memory). No external files, fonts, CDNs or trackers: it works offline on your home network.
- **The helper** (`web/runner.py`, systemd unit `bip-home-web`) runs on the server as root, because bip-home
  needs it (Docker, Tailscale, cron, `/opt/bip-home`). It listens on `/opt/bip-home/web/sock/runner.sock`, which
  only the page's user can open (file owner + the kernel's peer-credentials check). It runs **only** these
  actions, each mapped to a fixed `bip` command line:

  | Action | Command | Checked |
  |---|---|---|
  | facts, version, status, doctor, info, access_list, passkey, backup_list, apply | `bip web facts`, `bip status`, `bip doctor`, ... | nothing to check |
  | pair | `bip pair [mode]` | mode is lan / tailscale / domain |
  | invite | `bip invite <app> --adult/--kid NAME [--age N] [--mode M]` | app (`bipplay`, `bippic`, or `circle` = photos and videos in one QR code, no `--mode`), kind, name (1-40 characters, no shell or control characters, not starting with `-`), age 3-17 (BipPlay and circle); the parent PIN (4-12 digits) goes as an environment variable |
  | setup | `bip setup --yes` with `BIP_EMAIL`, `BIP_TZ`, `BIP_APPS`, `BIP_ACCESS`, `BIP_DOMAIN` | email, time zone, apps, mode, domain name; Cloudflare tokens checked and passed as environment variables |
  | access_add / access_remove | `bip access add <mode> [domain]`, `bip access remove <mode>` | as above |
  | backup / backup_dir | `bip backup [--to DIR]`, `bip config backup-dir DIR` | full path under `/mnt`, `/media`, `/srv`, `/home`, `/data`, `/backup` (at least 3 levels deep) or the bip-home folder; no `..` |
  | update_check / update | `bip update --dry-run`, `bip update --yes` | nothing to check |
  | password (only after the admin password is typed again) | `bip password` | its output is never kept |
  | buddy_status, buddy_backup, buddy_check | `bip buddy status`, `bip buddy backup`, `bip buddy check` ([buddy.md](buddy.md)) | nothing to check |
  | buddy_join | `bip buddy join [--name NAME]` | the code (`bipbuddy1.` + 40-2000 URL-safe characters) goes as the environment variable `BIP_BUDDY_CODE`, never in the argument list, blanked from the output; name as for invites |
  | buddy_invite | `bip buddy invite --name NAME --from NAME --quota GB [--mode M]` | names as for invites, space 1-100000 GB, mode |
  | buddy_allow_cleanup | `bip buddy allow-cleanup <id> --hours N` | id (`a-z0-9-`, 2-31 characters), hours 1-168 |
  | buddy_kit (only after the admin password is typed again) | `bip buddy kit [id] --stdout` | id as above; a quick call, never a job, its output (the printable kit) is never kept |

  Everything else is refused, including by the page itself (`bip uninstall`, `bip secret`, `bip logs`, and
  `bip buddy restore / cleanup / leave / remove`...). The two outputs that are secrets on purpose (`password`,
  `buddy_kit`) are refused as jobs: only the page's password-checked reveal can ask for them. Changes
  (setup, update, access, backup, apply) run one at a time; read-only actions can run meanwhile. Output is kept in
  memory for the last 20 jobs, with the Cloudflare tokens and PIN blanked out (any long `eyJ...` text too).
- **No terminal questions**: the helper runs `bip` with `BIP_YES=1` (the page asks everything up front) and
  `BIP_EMIT=1`, which makes `bip` add machine-readable lines (`::bip:: pair_link=...`, `invite_qr=...`,
  `passkey_link=...`, `cf_route=...`, `backup=...`) for the page to draw QR codes and buttons. The terminal output
  of `bip` is unchanged.
- **Tailscale sign-in**: `tailscale up` prints a sign-in link and waits; the page shows it as a button, and the
  setup goes on by itself once you've signed in.
- **Updates**: `bip update` also updates the page. The helper restarts itself with the new code once nothing is
  running; the page's container is rebuilt only when its code changed (you may have to sign in again).

## Security model

What the page protects: the ability to run the actions above. bip-home is powerful by nature (it runs as root to
manage Docker), so someone who signs in to the page can change your server **through those actions** (for example
remove an access, start an update, make an invite), but can't run other programs, read files, or reach Docker.

| Threat | Protection |
|---|---|
| Someone on the internet | The page listens only on the server's **private home-network address** (10.x, 172.16-31.x, 192.168.x; `bip web` refuses any other). Never `0.0.0.0`, never Tailscale's 100.x address, never through Tailscale Serve or Cloudflare. Nothing is opened on your router. |
| Someone on your Wi-Fi without the password | First sign-in only with the one-time link printed **on the server** (stored as a SHA-256 hash, deleted when used, 24 hours). Then the admin password: 10-200 characters, stored as a salted **scrypt** hash (N=16384, r=8, p=1) in `/opt/bip-home/web/data/admin.json` (mode 600). Failed sign-ins: 5 per address and 30 in total per 15 minutes, then refused. |
| Someone on your Wi-Fi, on a Bip box | The setup code is the same one-time token as the link: stored as a SHA-256 hash, works once, 72 hours after each start, **only while no admin password exists**, same rate limit (5 wrong codes per address, 30 in total, per 15 minutes). A code you choose needs 10+ letters and digits; a code the box makes has 60 random bits. It is written in clear in `bip-box.txt` on the boot drive (whoever holds the card or SSD controls the box anyway), and erased once the admin password exists. Trade-offs: [box.md](box.md#the-setup-code-and-its-trade-offs). |
| A malicious website you visit (CSRF, DNS rebinding) | Session cookie `HttpOnly; SameSite=Strict`; every POST needs the session's CSRF token in a header and a same-origin `Origin`/`Referer`; the `Host` header must be one of the page's own addresses; strict Content-Security-Policy (`default-src 'self'`, no inline scripts), `frame-ancestors 'none'`, `no-referrer`, `no-store`. Everything shown is inserted as text, never as HTML. |
| Secrets showing up | The page never has bip-home's secrets. The Cloudflare tokens you type go straight to the helper (environment variables, blanked from the output) and are kept only where `bip` keeps them. BipPic's admin password is shown only after typing the admin password again, and hidden after 60 seconds. One-time links are not logged (no access log). |
| A bug in the page | The container is unprivileged (its own user), read-only, has no Linux capabilities, `no-new-privileges`, 128 MB memory and 64 processes at most, and **no Docker socket**. The helper re-checks every request: a compromised page still gets only the fixed list of actions. |
| Forgot the password | `bip web --reset-password` on the server (needs administrator rights there). |

**Honest limits**

- The legacy LAN page is **plain HTTP** on your home network: a self-signed HTTPS certificate would show frightening browser
  warnings. Someone able to read your Wi-Fi traffic could read the page (Wi-Fi with WPA2/WPA3 encrypts it per
  device). Use it on a network you trust and a password you don't use elsewhere.
- The helper runs as root, like `bip` itself: the security relies on its short list of actions and checks. Read
  `web/runner.py` (about 400 lines): it is meant to be read.
- Sessions live in the page's memory: restarting the page (or an update of the page) signs everyone out.
- If the server's home address changes (no fixed address in your router), the page can't start on the old one:
  run `bip web` on the server (and give the server a fixed address in your router).
- One admin password for the whole page: there are no separate accounts.
- Restoring a backup is still done on the server ([restore.md](restore.md)).

## Files

| | |
|---|---|
| `web/runner.py` | the helper (host, root) |
| `web/app/server.py` | the page's server (container) |
| `web/app/static/` | the page: `index.html`, `app.js`, `style.css`, `icon.svg` |
| `web/Dockerfile` | the page's image |
| `web/tests/` | tests: `python -m pytest web/tests` (or `python -m unittest discover -s web/tests`) |
| `lib/web.sh` | `bip web`: builds and starts the page and the helper, makes sign-in links |
| `/opt/bip-home/web/data/` | the page's data: `admin.json` (password hash), `setup-token` (hash of the one-time link or setup code), `box` (this is a Bip box: the page asks for the setup code) |
| `/etc/systemd/system/bip-home-web.service` | the helper's service |
