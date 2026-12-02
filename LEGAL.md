# Legal notice and disclaimer

This page explains, in plain words, what bip-home is, what it is not, and who is responsible for
what. It does not replace the [LICENSE](LICENSE): if anything here seems to say something different,
the license wins.

bip-home is made by **the bip-apps contributors**, volunteers who build it for their own families and
share it with everyone.

## 1. Free, for good

- bip-home is **free software** (MIT license) and **non-commercial**. It costs nothing, and there is
  no paid version, no subscription and no hosted service.
- **No ads, no telemetry, no analytics.** bip-home sends nothing to the bip-apps contributors.
- **No account with us.** The accounts it creates (admin page, BipPic, Immich, Pocket ID) live only on
  your own computer.
- The project **sells nothing** and asks for no payment. If someone asks you to pay for bip-home, it
  is not us.

## 2. No warranty, no liability

bip-home is provided **"as is", without warranty of any kind**, and its authors are **not liable**
for any claim, damage or other liability arising from it. This is the MIT license's own rule (the
last paragraph of [LICENSE](LICENSE), in capital letters), and it applies to the extent the law
allows. In plain words:

- **Use it at your own risk.** bip-home changes the computer it runs on: it uses administrator
  rights (`sudo`), installs Docker and other programs, creates services, and can update, restore or
  uninstall them. A bug, a failed update or a mistake can break that computer's setup or lose data.
- **Read before you run.** You can read `install.sh` and everything it runs before you start (see
  the README). Install it on a computer you can afford to reset, not on one with important data you
  have not backed up.
- **The Bip box mini-PC installer erases the disk** of the computer it is started on (after a
  confirmation). Use it only on a computer meant for that.
- The bip-apps contributors are not liable for any damage or loss that comes from using bip-home or
  being unable to use it, **including lost photos, videos or data**, unless the law where you live
  says otherwise and cannot be overridden.

### You run your own server, and you keep the backups

The server is **your computer, under your control.** You are responsible for it: its security
(updates, passwords, who you invite, how phones reach it), its disk space, and the data on it.
bip-home's nightly backup does **not** include your photo files and is kept on the same disk by
default: keep your own copies on another disk or in another place (see the README's *Backups*). The
project **never receives** your photos, videos, settings or secrets, and cannot recover them for you.

### Backing up at a friend's

If you use **Back up at a friend's** ([docs/buddy.md](docs/buddy.md)), you and a friend lend each other disk
space. It is an arrangement **between the two of you**: the bip-apps contributors are not part of it.

- **Your copy at a friend's** is encrypted on your box with a password that only you have (on your printed
  recovery kit). **Lose the kit and your box, and the copy can't be opened by anyone**, including your friend
  and the bip-apps contributors. Your friend's box may also be switched off, break or be removed: it is one
  more copy, not a guarantee. Keep your own copies too.
- **When you keep a copy for a friend**, you store their **encrypted** data on your disk: you can't read it
  (bip-home gives you no way to). **Agree together** on the space, on how long you keep it, and on what happens
  when one of you stops (`bip buddy remove`). Only keep copies for people you know and trust to use it for
  their own photos and backups: you remain responsible for your own disk and internet connection.

## 3. What it installs

bip-home downloads and installs other programs from their official sources: BipPlay, BipPic,
Immich, Pocket ID, Caddy, cloudflared, restic and rest-server (only for Back up at a friend's), Docker,
Tailscale and their dependencies. Each keeps **its own
license and its own terms**, and bip-home's MIT license does not change them. Using Tailscale,
Cloudflare or a domain name also means accepting those providers' terms (for example, Cloudflare's
terms on video streaming).

## 4. Independence and trademarks

bip-home is an independent project. It is **not affiliated with, endorsed by or sponsored by**
Immich, Pocket ID, Docker, Tailscale, Cloudflare, Caddy, Raspberry Pi, Canonical (Ubuntu), Debian,
YouTube, Google, Amazon (Fire TV), or any other company or service it works with. Their names are
trademarks of their respective owners and are used here only to describe what bip-home works with.

## 5. Your responsibility

You are responsible for how you use bip-home and the apps it installs. In particular, please:

- **Follow the laws of your country** and the **terms of the services** you use with it.
- Read the legal notices of the apps you install:
  [BipPlay's LEGAL.md](https://github.com/bip-apps/BipPlay/blob/main/LEGAL.md) (videos: copyright,
  offline copies, service terms) and
  [BipPic's LEGAL.md](https://github.com/bip-apps/BipPic/blob/main/LEGAL.md) (photos: backups,
  sharing other people's photos).
- **Invites and QR codes:** you decide who joins your server and what you share with them. An invite
  works for anyone who has it while it is valid: share it only with the person it is for.
- **Keep secrets private**: the admin page password, `/opt/bip-home/secrets` and the backup files
  (they contain your keys).

## 6. Kids features

The kids features of the apps it installs are **tools to help parents, not a guarantee.** No filter
or setting is perfect. **Parents and guardians remain responsible** for supervising their children.

## 7. Privacy

What bip-home and the servers connect to is listed in the README's
[Privacy](README.md#privacy) section. In short: nothing is ever sent to the bip-apps contributors.

## 8. Concerns and contact

- **Public questions or concerns:** open an issue at
  <https://github.com/bip-apps/bip-home/issues>.
- **Private matters** (security problems, or anything you prefer not to make public): use GitHub's
  private report form, <https://github.com/bip-apps/bip-home/security/advisories/new>. See
  [SECURITY.md](SECURITY.md).

The contributors will read it and respond in good faith. Please do not send personal data you don't
need to.

## 9. Use and export

bip-home is made and shared for **personal, household use**, and the project itself is
non-commercial. (The MIT license still lets everyone use, copy, change and share the code under its
terms; this page adds no restriction to it.) You are responsible for complying with any rules on
using or exporting software, including encryption software, that apply where you live.

Nothing in this project, including this page, is legal advice.
