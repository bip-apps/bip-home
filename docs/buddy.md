# Back up at a friend's

**Even if your house burns, your photos are safe**, without a cloud subscription.

You and a friend (or your parents, your sister...) both have a Bip box. Every night, your box sends an
**encrypted** copy of your photos and backups to your friend's box, and theirs sends one to yours.

- **Your friend can't look at your photos.** Your box locks the copy before it leaves, with a password that
  only your box knows (and your printed recovery kit). Your friend's box only stores locked boxes.
- **Nobody can delete your copy through the network**, not even someone who broke into your own box: your
  friend's box only *adds* to it. Old versions are removed only when your friend says OK (see "Space").
- **It doesn't cost anything**: you lend each other some disk space. You agree together on how much.
- **It's checked**: every week a part of the copy is read back and verified, and your box tells you in plain
  words when something is wrong ("Alex's box hasn't been reachable for 5 days").

Under the hood: [restic](https://restic.net) (encrypted with AES-256, deduplicated: unchanged photos are never
sent twice) and restic's [rest-server](https://github.com/restic/rest-server) on your friend's box, in add-only
mode, with a size limit and a login just for you.

## What is copied

Every night, after the usual 3:30 backup:

- **your photos and videos** (the Immich library: originals and uploads; not the thumbnails and converted
  videos, which Immich makes again by itself);
- **the newest nightly backup**: settings and secrets, the photo database, BipPic's and Pocket ID's data,
  BipPlay's profiles and history (see the README, "Backups").

The first copy can take hours or days if you have many photos (it is slowed down on purpose so your internet
stays usable: `bip buddy limit`). If it is interrupted, it goes on where it stopped. After that, each night
only sends what changed.

## What your friend can and can't see

| Your friend can see | Your friend can't |
|---|---|
| that you have a copy on their box, and its size | your photos, their names, dates or number |
| when your box last sent something | your settings, passwords or anything inside |
| | delete or change your copy through the network (add-only) |

They could still unplug their box or delete the folder by hand (it's their disk): that's why you keep your
own photos at home too, and why your box warns you when the copy stops being updated.

## Step by step

Two people: **Alex** keeps a copy for **Sam**. (To do it both ways, do it twice, swapping roles.)

### 1. Alex: make a place for Sam

On Alex's admin page: **Backups > Keep a copy for a friend > Make a code for a friend**: Sam's name, Alex's
name, the space (in GB) you agreed on, and how Sam's box reaches Alex's (below). Or on Alex's box:

```bash
sudo bip buddy invite --name Sam --from Alex --quota 300
```

It shows a **QR code and a code** (`bipbuddy1.…`). Send it to Sam privately (it works once, for 7 days; if it
is not used it is removed by itself). Alex's box keeps only a fingerprint of the password inside.

How Sam's box reaches Alex's box (both are usually at home, behind their routers; nothing is opened on them):

- **Tailscale** (recommended, if Alex uses Tailscale): Alex **shares** the box with Sam: open
  <https://login.tailscale.com/admin/machines>, click the box, **⋯ > Share**, and send Sam the share link (or
  invite Sam's email). Sam opens it, signed in to **Sam's own** Tailscale account (the one Sam's box uses), and
  accepts. Alex's box then appears in Sam's Tailscale, under the same name.
  *Good to know*: sharing a machine lets Sam's devices reach that box, not the rest of Alex's network. Alex's
  apps keep asking for their own sign-in or key. To let Sam reach **only** the backup door, Alex can add this
  to Tailscale's Access controls (port: 100 + the store's port, `8560` for the first friend):
  `{"action": "accept", "src": ["autogroup:shared"], "dst": ["*:8560"]}` and make sure the other rules don't
  include `autogroup:shared` (with the default "allow all" rule, shared users reach every port).
- **Alex's own domain** (if Alex uses one, through the Cloudflare Tunnel): the copy goes to
  `https://backup.<Alex's domain>/sam/`, and only Sam's login opens it. If bip-home can't set Cloudflare up by
  itself, it prints one line to add in Cloudflare (*Public Hostname* `backup.<domain>`, *Path* `^/sam/`,
  *Service* `http://bip-buddy-sam:8000`): only Sam's store is reachable there, never BipPic or BipPlay.
  (Cloudflare's free plan is fine for this, but Tailscale is faster for big first copies.)
- **Home network**: both boxes in the same house (a test, or two families under one roof). The code carries
  the fingerprint of Alex's box's own certificate, so Sam's box checks it talks to the right box.

### 2. Sam: use the code

On Sam's admin page: **Backups > Back up at a friend's > Set it up**, paste the code (scan the QR code with the
phone's camera to get the text), give the friend's name, press the button. Or on Sam's box:

```bash
sudo bip buddy join 'bipbuddy1.…' --name Alex
```

Sam's box checks it reaches Alex's box, makes the encrypted repository there, and writes Sam's **recovery kit**.
The first copy starts that night (or right away: **Copy now**, `sudo bip buddy backup`).

### 3. Sam: print the recovery kit (important!)

The copy is locked with a password **only Sam's box knows**. If Sam's box is lost, the recovery kit is the
only way to open the copy. On the admin page: **Backups > At Alex's > Recovery kit** (type the page's password
again), or `sudo bip buddy kit`. It is a page with the passwords, the address, and the restore steps. **Print
it**, keep it with your important papers (not next to the box), then delete the file. Without it, nobody (not
you, not Alex, not the bip-home authors) can open the copy.

## Every day

Nothing to do. On the admin page (Backups) and with `sudo bip buddy status`: last copy, space used of the space
given, "verified N days ago", and warnings in plain words. `bip doctor` shows the same warnings.

| Warning | What to do |
|---|---|
| *Alex's box hasn't been reachable for 5 days* | Ask Alex if the box is on and online (and, with Tailscale, still shared with you). Copies resume by themselves. |
| *Your copy uses 90% of the space Alex gave you* | Ask Alex for more space, or for a clean-up (below). |
| *The last check found a problem* | `sudo bip buddy check --full`; if it still fails, ask for help (GitHub Issues). |
| *No recovery kit yet* | Print it (step 3). |

Commands: `bip buddy backup` (copy now), `bip buddy check [--full]` (verify now; the full check downloads the
whole copy), `bip buddy limit 2500` (upload limit in KiB/s, `0` = none; default 1250, about 10 Mbit/s).

## Space and clean-ups

Your friend's box never deletes anything you sent (add-only), so the copy grows a little every night (new
photos, and the changes of the database). Photos you delete stay in the old versions. When it gets full, or
once a year:

1. Sam asks Alex for a clean-up. Alex presses **Allow a clean-up (48 h)** on the admin page (or
   `sudo bip buddy allow-cleanup sam`).
2. Within those 48 hours, Sam runs `sudo bip buddy cleanup`: it keeps 7 daily, 8 weekly, 24 monthly and 10
   yearly versions, and removes the rest.
3. After 48 hours Alex's box is add-only again by itself.

Why like this: a box that was broken into could otherwise delete its own copy at the friend's. During the 48
hours that protection is off, so Alex allows it only when Sam asked (by phone, in person). The friend can't
clean up alone: they can't read the copy, so they can't tell which parts are old.

## Restore

On the new box (after a fire, a theft, a dead disk), with the recovery kit:

1. Install bip-home (README). Reach Alex's box the same way as before: with Tailscale, sign the new box in to
   **your** Tailscale account (Alex's shared box is still in it); with a domain, nothing to do.
2. Bring the copy back:

   ```bash
   sudo bip buddy restore --list                     # asks the kit's lines; shows the copies (dates)
   sudo bip buddy restore --to /mnt/big-disk/restore # restores the newest copy
   # or, with the kit file saved on the box: sudo bip buddy restore --kit recovery-kit.html --to ...
   ```

   It brings back `bip/photos/` (your photos) and `bip-home-restored-<date>.tar.gz` (a normal bip-home backup
   file with your settings and databases).
3. Set the box up with the same answers as before, then follow [restore.md](restore.md) with that file; put
   the photos back with `rsync -a /mnt/big-disk/restore/bip/photos/ /opt/bip-home/data/photos/` before
   starting Immich again.
4. Ask Alex for a new code to start copying again (`bip buddy join`), or keep the old copy as it is.

Test it once, on a spare computer or with `--list`: a backup you never restored is a hope, not a backup.

## Stop

- Sam stops copying to Alex's: `sudo bip buddy leave alex`. The copy stays on Alex's box until Alex removes it.
- Alex stops keeping Sam's copy: `sudo bip buddy remove sam` (keeps the encrypted files) or
  `sudo bip buddy remove sam --delete-data`. Tell Sam first, so Sam can back up somewhere else.

## Security, in short

| | |
|---|---|
| Encryption | restic: AES-256 (with a MAC), keys from the repository password (scrypt). The password is made on your box (30 letters, about 148 bits), kept in `/opt/bip-home/secrets/buddy/` (mode 600) and on your printed kit, and never sent. |
| The friend's store | one `restic/rest-server` container per friend: `--append-only`, `--private-repos` (a login only opens its own folder), `--max-size` (the agreed space); read-only, no Linux capabilities, its own user, 256 MB of memory. Listens on 127.0.0.1 (Tailscale Serve / Cloudflare Tunnel in front, HTTPS) or, on the home network, on the home address with its own certificate (pinned by the code). |
| Login | a random 25-letter password per friend, given once in the code; the store keeps only its SHA-1 (`{SHA}` htpasswd: safe for long random passwords, which can't be guessed). An unused code is removed after 7 days, and a used one can't start a second copy. |
| Your side | restic runs in a throwaway container: no capabilities except reading your files (`DAC_READ_SEARCH`), not on bip-home's private network, low CPU and disk priority, passwords as files, never on a command line or in a log (outputs are filtered). |
| The admin page | can make a code, use a code (passed as a secret, never shown in the log), copy now, check now, allow a clean-up, and download your kit (after its password is typed again). It can't restore, remove, leave or clean up: those are on the server only. |

## Settings

`BIP_BUDDY_DIR` (where friends' copies go, default `/opt/bip-home/data/buddies`: put it on a big disk),
`BIP_BUDDY_UPLOAD_KBPS`, `BIP_BUDDY_DOWNLOAD_KBPS`, `BIP_BUDDY_CHECK_DAYS`, `BIP_BUDDY_PORT`,
`BIP_DOMAIN_BACKUP`: see [settings.md](settings.md).
