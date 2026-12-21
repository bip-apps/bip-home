# Changelog

## Unreleased

- Add a key-free signed-preview preflight tool and tests: independently trusted signer, exact installed package and build, strictly increasing candidate versionCode, actual APK checksum and isolated cache-shaped staging. Device qualification and deployment remain separate.

- Admin Updates: read-only phone/TV cache inventory, including APK-only or invalid metadata; distinguish server software updates from app distribution.
- Server archives: explicit collection, integrity and publication failures; preserve previous archives on incomplete attempts, serialize archive jobs, and require a completed archive before server updates including self update. Do not claim rollback or restore is guaranteed.
- Document the Bip Home appliance product charter and staged release qualification.

- Align the admin page with Bip component geometry, semantic colors and visible keyboard focus; responsive navigation keeps all seven sections reachable without horizontal scrolling on phones.

- Refresh archive status independently in Backups; show the last completed friend copy, latest attempt and separate integrity result, including missing/stale/failed evidence. Label the existing copy/check jobs as applying to all friends.

- Admin dashboard: distinct configured-app cards, quick family/device actions, archive status with scope, and warnings separate from successful health checks. No new server endpoints or permissions.
- A failed or unknown server archive result no longer counts as an OK backup in `bip doctor`. The dashboard distinguishes recorded archive status from a photo copy or restore verification.

## 0.6.0 - 2026-12-05

### Added

- **Automatic safe updates, on by default**: every Sunday at 4:00, after the night's backup, `bip update` runs by
  itself (`--auto`) with the same steps as by hand: a backup first, each app checked, and anything that doesn't come
  back healthy returns to its previous version. Admin page → Updates: "Automatic updates: on/off" and when the last
  update ran and how it went. `bip config auto-updates off|on` (or `BIP_AUTO_UPDATE=off` when installing).
  Log: `/var/log/bip-home-update.log`.

### Changed

- **A stronger check after an update**: besides `/health`, BipPlay's profiles page must answer, and neither app may
  log a crash (Python traceback) while starting; otherwise it goes back to the previous version. (A library update
  once made every real request fail while the app still started.)
- **bip-home's own update checks its new scripts first** (`bash -n` on every script, the admin page's Python
  parsed): a broken download keeps the current version instead of running.

## 0.5.0 - 2026-12-02

### Added

- **Back up at a friend's** ([docs/buddy.md](docs/buddy.md), `bip buddy`, admin page Backups): two households
  with Bip boxes keep an **encrypted** copy of each other's photos and backups, with no cloud subscription.
  - Your side: `bip buddy join <code>` makes a [restic](https://restic.net) repository (AES-256, deduplicated) on
    the friend's box; its password is made on your box (secrets/buddy, mode 600) and printed only in your
    **recovery kit** (`bip buddy kit`, or the admin page after its password is typed again). Every night after
    the 3:30 backup (`bip buddy nightly` in the same cron line): the photos (not Immich's thumbnails and
    converted videos) and the newest nightly backup (unpacked, so it deduplicates), bandwidth-limited
    (`bip buddy limit`, default 1250 KiB/s), low CPU/disk priority, 3 retries (5, 20, 60 min), one run at a
    time. A different 1/52 of the data is read back and verified every week (`bip buddy check [--full]`).
    `bip buddy status` / the admin page / `bip doctor`: last copy, space used of the space given, "verified N
    days ago", plain-words warnings (unreachable for N days, 85%+ full, check failed, no kit yet).
    `bip buddy restore` (with the kit: file or typed) brings back the photos and a normal bip-home backup file.
  - The friend's side: `bip buddy invite --name Sam --quota 300` starts one `restic/rest-server` container per
    friend: `--append-only`, `--private-repos`, `--max-size`, read-only, no capabilities, its own user; a
    random login (only its `{SHA}` hash kept). The code (`bipbuddy1.…`, QR code) holds address, login and,
    for the home network, the store certificate's fingerprint; it works once, and is removed after 7 days if
    unused. Old versions are removed only in a window the friend opens (`bip buddy allow-cleanup`, 48 h, then
    add-only again by itself; `bip buddy cleanup` on your side).
  - Reached through Tailscale (the friend shares the box: Tailscale Serve on port 8560+), the friend's own
    domain (`backup.<domain>`, one Cloudflare path per friend, to that store only), or the home network
    (HTTPS with the store's own certificate, pinned by the code). Never published without a login.
  - Admin page helper: new fixed actions `buddy_status`, `buddy_join` (the code as a secret, never in the
    argument list or the output), `buddy_backup`, `buddy_check`, `buddy_invite`, `buddy_allow_cleanup`,
    `buddy_kit` (quick call only, after the admin password; never a job). The helper now refuses to run the
    two secret outputs (`password`, `buddy_kit`) as jobs.
  - Tests: `tests/buddy.sh` (codes, kit, settings, warnings, routes; no containers), `tests/buddy-e2e.sh` (real
    restic + rest-server on 127.0.0.1: copy, refused deletes, other logins refused, quota, clean-up window,
    restore with the kit), web tests for the new actions.
- New settings: `BIP_BUDDY_DIR`, `BIP_BUDDY_PORT`, `BIP_BUDDY_UID`, `BIP_BUDDY_UPLOAD_KBPS`,
  `BIP_BUDDY_DOWNLOAD_KBPS`, `BIP_BUDDY_CHECK_DAYS`, `BIP_BUDDY_CLIENT_NET`, `BIP_DOMAIN_BACKUP`.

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
