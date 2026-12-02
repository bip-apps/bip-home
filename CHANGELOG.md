# Changelog

## Unreleased

### Added

- **"Our videos" in BipPlay** (both apps installed): `BIPPLAY_BIPPIC_URL` (BipPic on the private Docker network) is
  written with the circle-invite settings, so BipPlay shows the family's own videos from BipPic (the family TV set,
  family only, stream only). `bip update` adds it to existing installs. See docs/settings.md.

- **LEGAL.md** (free forever, no warranty, what it installs, trademarks, your responsibility, contact) and
  **SECURITY.md** (private vulnerability reports), linked from a short "Free, open source, no warranty" box in the README.

## 0.4.0 - 2026-12-01

### Added

- **First-try guide** ([docs/first-try.md](docs/first-try.md)): steps for a first-time person, with a checklist and questionnaire for the observer. Clearer button names on the admin page and in `bip invite`.
- **Bip box** ([docs/box.md](docs/box.md)): a Raspberry Pi 4/5 or a mini-PC that a non-technical person finishes
  in the browser, without a screen or a terminal. Write the official Ubuntu Server image with Raspberry Pi Imager,
  copy `box/user-data` and `box/bip-box.txt` onto its boot drive, plug it into the router, open
  `http://bip.local:8090` and type the setup code. Mini-PC: `box/mini-pc/autoinstall.yaml` (Ubuntu Server
  automatic installation; erases the disk after a confirmation).
  - cloud-init settings: name `bip` (mDNS with avahi), an account `bip` without a password, SSH passwords and
    root off, updates at first start, then bip-home installed by `install.sh --box` (retried until it works).
  - `bip box enable | boot | status` (`lib/box.sh`): automatic security updates (unattended-upgrades, Docker
    included, restart at 5:00 when needed), SSH with keys only (optional `ssh_key=` in `bip-box.txt`), and at
    every start the admin page on the current home address.
  - **Setup code**: the code written in `bip-box.txt` (10+ letters and digits), or one the box makes (60 bits) and
    writes there and on a screen. It is the page's one-time sign-in token: SHA-256 only, works once, 72 hours
    after each start, only while no admin password exists, rate-limited; erased from the file once used.
- Admin page: **type a setup code** instead of opening the one-time link (`POST /api/claim`; also accepts a
  `bip web` token typed by hand).
- `install.sh --web --unattended`: no questions at all, starts the admin page without printing a sign-in link
  (`sudo bip web` prints one later). `install.sh --box`: the same, then `bip box enable`.
- `bip web --no-link`.
- Tests: `tests/box.sh`, `tests/test_box.py` (cloud-init files), setup-code tests in `web/tests/test_server.py`.

### Changed

- `bip web off` is remembered: a Bip box doesn't turn the page on again at its next start (`bip web` does).
- The installer waits for another apt (automatic updates) instead of failing.

## 0.3.0 - 2026-12-01

- Browser setup and admin page (`bip web`), one invite for photos and videos (`bip invite circle`).

## 0.2.0 - 2026-11-30

- `bip invite`: QR codes to add people to your circle.

## 0.1.0 - 2026-11-30

- One-command installer for BipPlay and BipPic home servers.
