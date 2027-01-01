# The Bip box: a home server without typing commands

> Legacy boot procedure. This is not the new secure Bip OS provisioning
> design. For the certificate-pinned, per-device enrollment development
> milestone and image-release requirements, see [Bip OS](bip-os.md).
> The following legacy procedure uses a local HTTP admin page and fetches
> an installer from a moving branch. It is not the baseline for the new
> appliance image.


A **Bip box** is a small computer (a Raspberry Pi or a mini-PC) that runs BipPlay and/or BipPic for your family.
You prepare its memory card on your own computer, plug the box into your internet router, and finish everything
from a phone or computer browser at **http://bip.local:8090**. No screen, no keyboard, no terminal.

It is the same bip-home as the one-command installer ([README](../README.md)), with the same admin page
([web.md](web.md)); only the first steps are different.

---

## 1. What to buy

### Option A: Raspberry Pi (recommended: small, silent, about 5 W)

| | Recommended | Also works |
|---|---|---|
| The board | **Raspberry Pi 5, 8 GB** (BipPic, or both apps) | Raspberry Pi 5 4 GB or Raspberry Pi 4 4/8 GB for BipPlay only |
| Power | The **official Raspberry Pi power supply** (27 W USB-C for a Pi 5; 15 W for a Pi 4) | Phone chargers often cause random crashes: avoid them |
| Case | A case with a **fan** (or the Pi 5 "Active Cooler") | |
| Storage | A **USB 3 SSD** (or an NVMe SSD with an M.2 HAT on a Pi 5), 256 GB or more (photos take room: count your phone's photo library x 2) | A good **microSD card**, 64 GB or more, "A2" class: slower, and cards wear out with years of use |
| Network | An **Ethernet cable** to your internet router | Wi-Fi: possible, see [Troubleshooting](#troubleshooting), but a server is much more reliable on a cable |
| To prepare it | A computer (Windows, Mac or Linux) and a card reader or a USB port for the SSD | |

### Option B: a mini-PC (more power, for big photo libraries)

Any 64-bit PC (Intel or AMD), for example a mini-PC with an Intel N100 processor, **8 GB of memory or more**
and an SSD. You also need, **only during the installation**: a USB stick (4 GB or more), a screen and a keyboard.
Its disk will be **erased**.

---

## 2. Prepare the Raspberry Pi (about 15 minutes)

1. **Get the Bip box files.** On <https://github.com/bip-apps/bip-home>, press the green **Code** button, then
   **Download ZIP**. Open (unzip) the file you downloaded. Inside, the **`box`** folder has two files you need:
   `user-data` and `bip-box.txt`.
2. **Install Raspberry Pi Imager** from <https://www.raspberrypi.com/software/> and open it.
3. In Imager:
   - **Device**: your Raspberry Pi (5 or 4).
   - **Operating system**: *Other general-purpose OS* > **Ubuntu** > **Ubuntu Server** (the newest **LTS**,
     **64-bit**; for example 24.04 LTS or 26.04 LTS). Not "Desktop".
   - **Storage**: your SSD or microSD card. **Everything on it will be erased.**
   - When Imager asks whether to apply **OS customisation** settings, choose **No** (or skip it): the Bip box
     file below does that part.
   - Write, and wait until Imager says it's done. It ejects the card or SSD.
4. **Plug the card or SSD back into your computer.** A drive called **`system-boot`** appears. (Windows may
   offer to "format" another part of the disk: **always say Cancel**.)
5. **Copy `user-data` and `bip-box.txt`** from the `box` folder onto `system-boot`. When asked, **replace** the
   `user-data` that is already there.
6. **Choose your setup code.** Open `bip-box.txt` on `system-boot` (Notepad on Windows; TextEdit on a Mac) and
   write a code after `setup_code=`: at least **10 letters and numbers**, for example three words you like and a
   number. Don't reuse a password. **Write it down**: you'll type it once, in step 3 below. Save the file.
   (You can also leave it empty: the box then makes a code and writes it in this same file. You'd have to turn
   the box off and put the card back in your computer to read it, so choosing one yourself is easier.)
7. **Eject** the drive properly (Windows: *Safely remove*; Mac: drag it to the bin), then put the card or SSD in
   the Raspberry Pi.

## 3. Start the box and finish in your browser (about 30 minutes, mostly waiting)

1. Plug the Pi into your **router with the Ethernet cable**, then plug in the **power**.
2. **Wait about 20-30 minutes** (up to an hour on a microSD card). The box installs updates, then bip-home and
   Docker. Its lights blink; that's normal. Don't unplug it.
3. On a phone or computer **connected to your home Wi-Fi**, open **http://bip.local:8090**.
   - "Can't reach this page"? Wait 10 more minutes and reload. Still not? Use the box's address instead (see
     [Troubleshooting](#troubleshooting)): **http://192.168.1.x:8090**.
4. Type your **setup code**. Capitals, spaces and dashes don't matter.
5. **Choose your admin password** (10 characters or more). From now on, it's what you use to open this page.
   The setup code stops working, and the box erases it from `bip-box.txt`.
6. Answer the four questions (your email, time zone, which apps, how your phones reach the box), press
   **Install**, and follow the buttons. It's the same page as in the [README](../README.md#easiest-way-set-up-in-your-browser):
   at the end you get the QR codes for your phones and TVs.

Bookmark **http://bip.local:8090**: it's your box's admin page (status, invites, backups, updates).

---

## Mini-PC: prepare it (about 30 minutes)

> **The installation erases the mini-PC's disk** (the largest disk inside it). Copy anything you want to keep first.

1. Download **Ubuntu Server** (the newest LTS, "amd64") from <https://ubuntu.com/download/server>: a `.iso` file.
2. Get the Bip box files as in step 1 of the Raspberry Pi part (the `box/mini-pc` folder).
3. Make the USB stick, one of these two ways:
   - **Windows, one stick**: write the `.iso` with **Rufus** (<https://rufus.ie>; choose "ISO image mode" if it
     asks). Then copy **`box/mini-pc/autoinstall.yaml`** to the top of the stick. Optional: also copy
     `box/bip-box.txt` there, with your setup code in it (see step 6 of the Raspberry Pi part).
   - **Mac, Linux or Windows, two sticks**: write the `.iso` with Raspberry Pi Imager (*Use custom*) or balenaEtcher.
     Take a **second** USB stick, format it (FAT32 / "MS-DOS (FAT)") with the name **`CIDATA`**, and copy onto it
     the two files of **`box/mini-pc/cidata`** (`user-data` and `meta-data`).
4. Plug the screen, the keyboard, the Ethernet cable and the stick(s) into the mini-PC. Turn it on and open its
   **boot menu** (usually a key like **F7, F10, F11, F12 or Esc** right after power-on) to start from the USB stick.
5. Choose *Try or Install Ubuntu Server*. After a minute it asks **"Continue with autoinstall?"**: type **yes**
   and press Enter only if you agree to erase the disk. The installation takes 10-20 minutes and restarts.
6. When the screen asks you to, **remove the USB stick(s)**. The mini-PC restarts and installs bip-home by itself
   (20-30 minutes).
7. When it's done, the screen shows the address and the **setup code** above the login prompt (press Enter if
   it doesn't refresh). Then continue with step 3 of [Start the box](#3-start-the-box-and-finish-in-your-browser-about-30-minutes-mostly-waiting).
   You can unplug the screen and keyboard afterwards.

There is no password to log in on the mini-PC's screen, on purpose (see [Security](#security)).

---

## What the box does by itself

- **Security updates** are installed every day (Ubuntu's *unattended-upgrades*, Docker included). When an update
  needs a restart, the box restarts at **5:00** in the morning; everything starts again by itself.
- **bip-home updates**: on the admin page, *Updates* (a backup is made first, and it goes back if something fails).
- **Backups** every night at 3:30. Put them on **another disk** (admin page > *Backups*): a USB disk plugged into
  the box is fine.
- **Its address**: `bip.local` works on most computers and phones. If your router gives the box another address,
  the page follows it at the next start.

---

## The setup code and its trade-offs

The admin page must be sure that the person who sets it up is **you**, not another device on your Wi-Fi
(a guest's phone, a hacked smart plug). On a normal install, `bip web` prints a one-time link on the server's
screen. A box has no screen, so it uses a **setup code that only someone holding the card or SSD can know**:

| | |
|---|---|
| Where it comes from | You write it in `bip-box.txt` (recommended), or the box makes one (12 characters, 60 random bits) and writes it there, and shows it on a screen plugged into the box. |
| How it's kept | The page keeps only a **SHA-256 hash** of it, like `bip web`'s link (it is the same mechanism). |
| When it works | **Once**; **72 hours** after each start of the box (unplug and replug to get 72 more hours); **only until an admin password exists**. Then it is erased from `bip-box.txt`. |
| Who can try it | Only devices on your **home network**: the page listens on the box's home address only, never on the internet. |
| Guessing | **5 wrong codes** per device and **30 in total** per 15 minutes, then it waits. A code you choose must have **10+ letters and numbers** and isn't accepted if too simple (`AAAAAAAAAA`). |

What we chose **not** to do, and why:

- **"The first person who opens the page owns the box"** (no code at all): simplest, but any device on your Wi-Fi
  could take your box in the minutes after it starts, and you couldn't tell.
- **A code chosen in Raspberry Pi Imager**: Imager can't carry custom settings like this one.
- **A code printed on a sticker or a fixed default password**: the same for everyone, so no protection.

Honest limits of this choice:

- The code is in clear in `bip-box.txt` until it's used. Anyone who can take the card or SSD out of the box
  can read it, but they could also change anything on the box: keep the box somewhere private.
- Someone on your Wi-Fi can't guess a good code, but could **make you wait** by typing 30 wrong codes
  (15 minutes). Unlikely at home; if it happens, wait and try again.
- A weak code you choose (for example `password12`) is easier to guess in 72 hours: use three words and a number.

---

## Security

- **No password exists on the box.** Ubuntu's account is replaced by an account `bip` **without** a password:
  nobody can sign in on a screen or over SSH with a password. Root can't sign in either.
- **SSH is off for everyone, unless you add your key**: put your *public* SSH key after `ssh_key=` in
  `bip-box.txt` (before the first start, or later: it's read at every start). Passwords never work over SSH.
- **The admin page** listens only on your home network ([web.md](web.md#security-model)). **BipPlay and BipPic are
  never on the internet by default**: they listen on the box itself, and you choose how your phones reach them
  (Home Wi-Fi, Tailscale, or your own domain: only the last one is public, and only if you set it up).
- **Nothing is opened on your router.** bip-home doesn't add a firewall: every service is published only on the
  addresses that need it (`127.0.0.1`, the home address, or Tailscale), which is stricter than a firewall rule
  Docker could bypass.
- **Updates** are automatic (see above).

---

## Troubleshooting

| Problem | Try |
|---|---|
| `http://bip.local:8090` doesn't open | Wait: the first start takes 20-60 minutes. Some devices (older Android phones) don't know `.local` names: use the address instead (next line). |
| What is the box's address? | Your router's page or app lists connected devices: look for **bip**. The address looks like `192.168.1.x` (or `10.0.0.x`). Open `http://<that address>:8090`. |
| "Use the address printed by `bip web`" | You have two boxes (the second one is `bip-2.local`), or used another name: open the box's address (previous line) instead. |
| "That code doesn't work" | Check `bip-box.txt` (turn the box off first: unplug it, put the card in your computer). If the box made a new code, it's written there, with a note. 72 hours passed? Unplug and replug the box: the code works again for 72 hours. |
| "Too many tries" | Wait 15 minutes. |
| The page asks for a password I don't have | The admin password was already chosen (by you, earlier?). Forgot it: see the next line. |
| Forgot the admin password | Add your SSH key to `bip-box.txt`, then `ssh bip@bip.local` and `sudo bip web --reset-password`. Without SSH: re-flash the card (your photos are on it: back them up first, see [restore.md](restore.md)). |
| Nothing after an hour | Is the Ethernet cable in the router (not a "WAN" port)? Is the power supply the official one? With a screen plugged in: the box writes its progress to `/var/log/bip-box-install.log` (with SSH: `sudo tail /var/log/bip-box-install.log`). Unplug and replug: the installation starts again where it stopped. |
| Wi-Fi instead of a cable | Possible but not recommended. In Raspberry Pi Imager, use OS customisation **only for Wi-Fi** (not for the user name or password), then still copy `user-data` and `bip-box.txt` as above: the Wi-Fi settings are in another file (`network-config`) that is kept. |
| Raspberry Pi OS instead of Ubuntu | Raspberry Pi OS (64-bit, Trixie or newer) also reads `user-data`, but the Bip box is tested with Ubuntu Server: use Ubuntu. |

---

## How it works (for the curious)

```
 your computer                               the box, first start                      every start after
 -------------                               --------------------                      -----------------
 Imager writes Ubuntu Server                 cloud-init reads user-data:               bip-box.service:
 you copy user-data + bip-box.txt  ------->    name "bip", account without password,    bip box boot
 onto the boot drive                           SSH passwords off, updates, avahi          - admin page on the current
                                               bip-box-install.service:                     home address
                                                 install.sh --box  (retries until OK)     - setup code from bip-box.txt
                                                   bip box enable                           (until a password exists)
                                                     auto-updates, SSH keys only,         - SSH key from bip-box.txt
                                                     bip-box.service, bip box boot        - message on a screen
```

| File | What it is |
|---|---|
| `box/user-data` | cloud-init settings for the Raspberry Pi (copied onto `system-boot`) |
| `box/bip-box.txt` | your choices: `setup_code=`, `ssh_key=` |
| `box/mini-pc/autoinstall.yaml` | Ubuntu Server automatic installation for a mini-PC, with the same settings inside |
| `box/mini-pc/cidata/` | the same, for the second-stick way (`user-data` + empty `meta-data`) |
| `lib/box.sh` | `bip box enable` / `bip box boot` / `bip box status` |
| `install.sh --box` | installs bip-home without questions, then `bip box enable` (`--web --unattended` does the same without the box part, and prints no link) |
| `/etc/bip-box/box` | marks a computer as a Bip box (`bip box enable` refuses to change system settings without it) |
| `/etc/apt/apt.conf.d/52bip-box` | automatic updates and the 5:00 restart |
| `/etc/ssh/sshd_config.d/10-bip-box.conf` | SSH: keys only, no root |
| `/var/log/bip-box-install.log` | the first installation's progress |
| `/var/log/bip-box.log` | what `bip box boot` did at each start (never the code) |

**Why not a ready-made Bip box image to download?** It would be a 1-2 GB file to rebuild and host for every Ubuntu
update, one more thing to trust, and it would age between releases (the first start would install months of
updates anyway). The official Ubuntu image plus one small text file gets the same result, always up to date. A
script that adds the two files to the official image could come later if copying files proves too hard.

**What is downloaded at the first start**: Ubuntu's updates, Docker (get.docker.com), bip-home (GitHub,
`main` branch), then what you choose on the page (see the README's [Privacy](../README.md#privacy)).

## Not tested yet

The Bip box files were checked with cloud-init's own validator and the `bip box` steps were run on a test
server, but **the whole path has not yet run on a real Raspberry Pi or mini-PC**. In particular: Raspberry Pi
Imager's current screens, Ubuntu Server on a Pi 5 booting from an SSD, the mini-PC automatic installation
(`autoinstall.yaml` on a Rufus stick, and the `CIDATA` stick), and Wi-Fi set in Imager. Reports are welcome.
