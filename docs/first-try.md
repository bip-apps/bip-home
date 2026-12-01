# First try with a real person

A guide for the first "real person" test of bip-home, BipPlay and BipPic. One person, the **tester**, sets up their own
circle (a home server and the apps) with no help. A second person, the **observer** (usually whoever maintains the
server), watches, takes notes, and only helps when the tester is really stuck.

- **Part A** is for the tester. Print it or open it on a second screen. It uses the exact words the screens show.
- **Part B** is for the observer: a checklist, what success looks like, how to collect logs safely, and a short
  questionnaire.
- **Reset** explains how to remove everything so you can try again.

> Use test photos and test videos for this. The "Reset" section at the end deletes the test server, including any
> photos on it.

---

## Part A: for the tester

You will set up a small server at home for your family's photos (BipPic) and videos (BipPlay), connect your phone
and your TV, and invite someone else. Go at your own pace. If something is unclear, say it out loud: that's exactly
what we want to learn.

### What you need

- **A computer that stays on.** An old PC or laptop, or a mini-PC, with **Ubuntu 22.04+ or Debian 12+** already
  installed. It needs **8 GB of memory** for photos and videos together, and enough free disk space for your photos.
  It must be plugged into your home network (a cable is best).
- **An Android phone** (Android 10 or newer), on your home Wi-Fi.
- **A Fire TV or Android TV** (optional, for the video step).
- **About an hour.** Most of it is waiting while the server installs.
- **An email address.** It becomes your admin account. It stays on your server.
- **A Tailscale account** (free; you can sign up with Google, Microsoft or Apple during setup). Tailscale lets your
  phones and TVs reach the server at home and away.
- **A second phone** for the "invite someone" step (a family member's, or a spare one).

> No Linux computer? A **Bip box** (a Raspberry Pi or a mini-PC you prepare by copying two files, then finish from
> your phone's browser) is described in [box.md](box.md). This guide uses your own computer; a second test with a
> Bip box is a good idea.

### 1. Start the installer

1. On the server computer, open a **Terminal**.
2. Type this one line, then press Enter:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh | bash
   ```

3. It may ask for your computer's password (that's `sudo`). Type it and press Enter. Nothing shows while you type:
   that's normal.
4. It asks: **"Where do you want to answer the four questions?"** Press **1** (in a browser), then Enter.

**You should see:** a big QR code and a link like `http://192.168.1.20:8090/setup?token=...`.

### 2. Finish in your browser

1. On your phone (on your **home Wi-Fi**), scan the QR code with the camera. Or type the link on another computer.
2. **"Welcome to bip-home"**: choose a password for this page (**at least 10 characters**; a few words you'll remember
   work well). Type it twice, then tap **Save and continue**.
3. Answer the four questions. Tap **Next** after each one.
   1. **Your email.**
   2. **Your time zone.** Your phone's own is already filled in.
   3. **Which apps?** Choose **Both** ("most families").
   4. **How will your phones and TVs reach the server?** Choose **Tailscale** ("recommended").
4. **"Ready to install"**: check your answers, then tap **Install**.

**You should see:** "Installing bip-home" and a line that changes as it works. The first install takes **5 to 20
minutes**. You can close the page and come back: it keeps going.

5. Halfway through, a **Sign in to Tailscale** button appears. Tap it, sign in (or sign up), and approve this
   computer. Then come back to the page: it goes on by itself.
6. At the end, an **Add my passkey** button appears. Tap it. On the page that opens, choose **Add Passkey** and
   confirm with your fingerprint, face or PIN. This is how you'll sign in to BipPic.

**You should see:** **"All set!"**, then two cards: **"Connect a phone or TV to BipPlay"** (a QR code and an 8-letter
code) and **"BipPic"** (an address). Keep this page open for the next steps. Then tap **Open my admin page** whenever
you like: that's where you'll come back later (Status, Invite someone, Connect a device, Backups, Updates, Access,
Settings).

### 3. Install Tailscale on your phone

1. Install **Tailscale** from the Play Store.
2. Open it and sign in with **the same account** you used in step 2.

**You should see:** Tailscale says it's connected.

### 4. Install BipPlay and BipPic on your phone

The apps aren't in the Play Store: you download them from GitHub.

1. On your phone, open the browser and go to `github.com/bip-apps/BipPlay/releases`.
2. Under the newest version, tap the phone app's `.apk` file to download it.
3. Open the downloaded file. Android may say your browser isn't allowed to install apps: tap **Settings**, turn on
   **Allow from this source**, then go back and tap **Install**.
4. Do the same for BipPic, from `github.com/bip-apps/BipPic/releases`.

**You should see:** two new apps, BipPlay and BipPic. If Android shows a warning about an unknown app, read it,
then choose to install anyway.

### 5. Connect BipPlay

1. Open **BipPlay**. A short tour explains the app: swipe, or tap **Next**, then **Done** (or **Skip**).
2. Go to **Settings**, then the **Home server** part, and tap **Scan QR code**.
3. Scan the QR code on the **"Connect a phone or TV to BipPlay"** card.
4. BipPlay asks **"Join the circle at ...?"**. Tap **Join**.

**You should see:** "You're in", and your profile. The code works once and only for a few minutes. If it has
expired, open your admin page, go to **Connect a device**, and tap **Make a BipPlay code**.

### 6. Connect BipPic

1. Open **BipPic**. A short tour (three pages) explains the app. Tap **Next**, then **Done**.
2. In **Server address**, type the address shown on the **"BipPic"** card (it looks like
   `https://myserver.tail1234.ts.net:8443`), then tap **Continue**.
3. Tap **Sign in with passkey** and confirm with your fingerprint, face or PIN.

**You should see:** your photo timeline (the photos on this phone first).

### 7. Choose what BipPic backs up

Right after you sign in, BipPic asks **"Back up this phone?"**: back up automatically (on or off), which folders
(**Camera** to start; **Change** to pick others), videos, and Wi-Fi only. Choose, then tap **Done**. Nothing is sent
before you tap **Done**.

To change it later:

1. Tap the **round button with your initial** at the top right: that's **Settings**.
2. In **Backup**, look at each line and change what you want:
   - **Back up automatically**: on or off. Off means nothing is sent until you tap **Back up now**.
   - **Folders to back up**: tick the folders you want (for example Camera, WhatsApp images, Screenshots).
   - **Back up videos**: "Photos and videos", or "Photos only".
   - **Only photos taken from today on**: turn it on if you don't want your older photos sent.
   - **Only on Wi-Fi** ("Saves mobile data"). If it's on, you can also allow **Use mobile data for photos**.
   - **Only while charging** ("Saves battery").
3. Tap **Back up now** if you want to start right away.

**You should see:** under **Back up now**, a line such as "Backing up… 12 left", then "Everything chosen is on the
server". Turning backup off or unticking a folder never deletes anything.

### 8. Send a video to the TV

**Install BipPlay on the Fire TV** (skip this part if it's already installed):

1. On the Fire TV, install the **Downloader** app (search for "Downloader" in the Amazon Appstore) and **Tailscale**.
   Sign in to Tailscale with the same account.
2. Allow Downloader to install apps: **Settings > My Fire TV > Developer options > Install unknown apps > Downloader:
   On**. (If you don't see **Developer options**: **Settings > My Fire TV > About**, then click on the device name
   7 times.)
3. Open Downloader, type `github.com/bip-apps/BipPlay/releases`, and download the **TV** app's `.apk`. Install it.

**Connect the TV:**

1. On your admin page, go to **Connect a device** and tap **Make a BipPlay code**.
2. On the TV, open BipPlay: **Settings > Home server**. In **Server address** type the address shown under the QR
   code, and in **Token** type the 8-letter code. Save.

**Send a video:**

1. On your phone, open a video in BipPlay.
2. Tap **Watch on…** and choose your TV.

**You should see:** the video continues on the TV, at the same moment.

### 9. Invite someone (an adult, then a kid)

On your **admin page**:

1. Go to **Invite someone**.
2. Choose **Photos and videos** ("one QR code"), then **An adult**, and type their **First name**.
3. Tap **Make the invite**.

**You should see:** a QR code, a code, and how long it works (once; photos 2 days, videos 7 days).

On **the other person's phone** (let them do it themselves if they're here):

1. Install and sign in to **Tailscale** with your account (the server is on your private Tailscale network).
2. Scan the QR code with the phone's camera. A page opens with **BipPic** (photos) and **BipPlay** (videos) to
   download. Install both (as in step 4).
3. Open BipPic and tap **Join with an invite**. Scan the same QR code.
4. BipPic asks **"Join the circle at ...?"**. Tap **Join**.
5. **"Create your profile"**: their name and email, then **Send**.
6. **"Waiting for approval"**: on **your** phone, open BipPic, go to the **Family** tab and tap **Approve**.
7. On their phone: **"You're in!"**. Tap **Create my passkey**, follow the steps, then **Sign in with my passkey**.
8. Tap **Also join videos in BipPlay**. BipPlay opens on their own profile.

**Then do it again for a kid:** same steps, but choose **A kid**, and type their age in **Age (optional)** (3 to 17).
On the kid's phone, BipPlay opens with the kids rules: when a video is held back, the kid taps **Ask a parent** and
a parent decides.

### 10. Free up space on your phone, safely

BipPic **never deletes anything by itself**. You choose, you approve, and it checks each file with the server first.

1. Open **Settings** (your initial, top right), then **Free up space on this phone**.
2. Read the list: these photos and videos are already safe on the server. **Keep favourites on the phone** and **Keep
   the last 30 days on the phone** are there to help you keep some.
3. Choose what to remove (or **Select none**, then pick a few), then tap **Remove ...**.
4. Read the question **"Remove ... items from this phone?"**, then tap **Remove**. Android asks you to confirm too.

**You should see:** the phone's free space go up. The photos are still in BipPic (they come from the server now).
Removed items stay in Android's trash for 30 days.

To remove just a few photos instead: in the **Photos** tab, long-press to select them, tap **More**, then **Remove
from this phone**.

> Careful: in the same **More** list, **Delete from BipPic** is different. It puts the photos in the server's trash,
> **for everyone in the family**. For this test, don't use it.

You're done. Thank you!

---

## Part B: for the observer

### Before the test

- [ ] The server computer has Ubuntu or Debian installed, is on the home network, and has 8 GB of memory or more.
- [ ] Both phones are charged and on the home Wi-Fi. The test phone has a few **test** photos in its camera folder.
- [ ] Check that the GitHub releases pages have the phone and TV `.apk` files the guide talks about.
- [ ] Agree with the tester: think out loud, there are no wrong answers, the observer won't help unless asked or
      stuck for more than 3 minutes.
- [ ] Have a timer, and this page printed (or open) to fill in.
- [ ] No real family photos on the test phone if the "Reset" will be run afterwards.

### Step by step

Fill one row per step. "Hesitated" = paused, scrolled back and forth, or asked "what now?". Write down **the exact
words** they didn't understand.

| Step | Time taken | Where they hesitated | Words they didn't understand | Errors seen (exact text) | Needed help? (Y/N) | Notes |
|---|---|---|---|---|---|---|
| 1. Start the installer (terminal, sudo, choose 1) | | | | | | |
| 2a. Open the link, choose the page password | | | | | | |
| 2b. The four questions | | | | | | |
| 2c. Install, Sign in to Tailscale | | | | | | |
| 2d. Add my passkey (Pocket ID) | | | | | | |
| 3. Tailscale on the phone | | | | | | |
| 4. Install the apps from GitHub (unknown sources) | | | | | | |
| 5. Connect BipPlay (Scan QR code, Join) | | | | | | |
| 6. Connect BipPic (address, Sign in with passkey) | | | | | | |
| 7. Backup choices (finding Settings, each toggle) | | | | | | |
| 8a. Fire TV: Downloader, unknown apps, install | | | | | | |
| 8b. Connect the TV (address + 8-letter code) | | | | | | |
| 8c. Watch on… | | | | | | |
| 9a. Invite an adult (admin page) | | | | | | |
| 9b. Adult joins: BipPic, approval, passkey, BipPlay | | | | | | |
| 9c. Invite and join a kid | | | | | | |
| 10. Free up space / Remove from this phone | | | | | | |

Total time from step 1 to the end of step 6: ______ min. Total for everything: ______ min.

### What success looks like

- [ ] Server set up (steps 1-2) and both apps connected on the tester's phone (steps 3-6) in **under 30 minutes of
      the tester's own time** (the waiting during "Installing bip-home" is counted separately), **without help**.
- [ ] The invited person joined **both apps with one QR code** (BipPic, then **Also join videos in BipPlay**).
- [ ] The kid ended up on a kid profile in BipPlay, with the kids rules.
- [ ] A video went from the phone to the TV with **Watch on…**.
- [ ] The tester can say, in their own words, what BipPic backs up (which folders, videos or not, Wi-Fi or not).
- [ ] **No confusion about deletion**: the tester can explain the difference between "Remove from this phone" and
      "Delete from BipPic", and knows BipPic never deletes by itself.
- [ ] No error message the tester couldn't act on alone.

### Don't help with these (unless stuck more than 3 minutes)

The point is to find where the guide and the screens fail. Help too early and we learn nothing. Don't step in for:

- choosing the page password or answering the four questions;
- finding **Install**, **Sign in to Tailscale**, **Add my passkey**;
- allowing installs from the browser, or Android's warning about unknown apps;
- finding **Settings > Home server > Scan QR code** in BipPlay, or **Join with an invite** in BipPic;
- finding BipPic's **Settings** (the round button with their initial);
- choosing backup options;
- finding **Watch on…**;
- making an invite on the admin page;
- **Free up space on this phone** and the confirm dialogs.

**Do** help right away if: something could lose real data, the tester is about to tap **Delete from BipPic** on
photos they care about, they're getting upset, or an error clearly comes from a bug (note it, then help).
When you do help, write down what you said, and give the smallest hint that works ("look at the top right") before
the answer.

### Collecting logs safely

Start with `bip doctor`, on the server:

```bash
bip doctor
```

It checks disk, memory, Docker, every service, Tailscale, the certificates and backups, and explains each problem
with "What to do". **It never prints secrets**: keys, tokens and passwords are only compared or checked ("Cloudflare
tunnel token is set", "BipPic and BipPlay are linked"), never shown. (Checked in `lib/doctor.sh`.)

It **does** print addresses: the server's Tailscale name (like `myserver.tail1234.ts.net`), its home address (like
`192.168.1.20`), a domain name if one is used, and folder paths. Before you share its output (in an issue, a chat):

- replace the Tailscale name, home address and any domain with placeholders (`myserver.tail1234.ts.net`,
  `192.168.1.x`, `photos.example.org`);
- copy only the lines with a problem and their "What to do".

The admin page shows the same thing: **Status > Check again**.

Be more careful with these:

- `bip logs [service]` (bipplay, bippic, pocket-id, caddy, cloudflared, immich): service logs can contain names,
  emails, video titles, photo file names and addresses. Read them yourself; share only the error lines, cleaned up.
- **Never share** the output of `bip password`, the admin page's **Show my BipPic password**, invite or pairing QR
  codes and links, files from `/opt/bip-home/secrets/`, `/opt/bip-home/bip.conf` (it has the email), or backup files
  (`bip-home-<date>.tar.gz` contain the secrets).
- Screenshots: crop out QR codes, codes, emails, names and photos.

### After the test: questionnaire

Ask the tester (and the invited person, for questions 4-5). 1 = strongly disagree, 5 = strongly agree.

| # | Question | 1-5 |
|---|---|---|
| 1 | Setting up the server was easier than I expected. | |
| 2 | I always knew what to do next, without asking. | |
| 3 | I understand what BipPic backs up from my phone, and what it doesn't. | |
| 4 | Joining with one QR code was simple. | |
| 5 | I'm sure BipPic won't delete my photos without asking me. | |
| 6 | I would set this up for my own family. | |

Open questions:

- What was the most confusing moment? What word or screen?
- Was there a moment you were worried you'd break or lose something?
- What would you tell a friend before they try it?

---

## Reset to try again

`bip uninstall` exists and removes most of it. It doesn't remove everything (see the list after the commands), so a
few things are done by hand.

> This deletes the test server **and every photo on it**. If the tester used **Free up space** with photos that are
> now only on the server, get them back first (in BipPic: select them, **More > Save to this phone**), or from
> Android's trash (30 days).

### On the server

```bash
bip uninstall --delete-data
```

It asks **"Continue?"**, then asks you to **type `DELETE`**. It:

- stops and removes the services (BipPlay, BipPic, Immich, Pocket ID, Caddy, the admin page and its helper service),
  their data volumes, the built app images, and the private Docker network;
- removes the Tailscale Serve ports it published, the nightly backup job (`/etc/cron.d/bip-home`) and the `bip`
  command;
- deletes `/opt/bip-home` (settings, secrets, photos, databases, backups inside it).

Without `--delete-data`, `bip uninstall` keeps `/opt/bip-home`, and a reinstall picks up the old settings and
accounts. For a clean retry, use `--delete-data`.

What `bip uninstall` **doesn't** remove (do it by hand if you want a truly fresh start):

- **Photos or backups outside `/opt/bip-home`** (if another folder was chosen): it says which ones it kept. Delete
  them yourself.
- **Docker images that were downloaded** (Immich, Pocket ID, Caddy, the Python base image...). See them with
  `docker images`, remove them with `docker image rm <name>`. Use `docker image prune -a` only if nothing else on
  this computer uses Docker.
- **Docker, Tailscale, git, curl, openssl, python3, qrencode** themselves. Keeping them is fine: the next install
  just skips them.
- **The server in your Tailscale network.** On the server: `sudo tailscale logout`, then remove it on the Tailscale
  admin page (Machines). Otherwise the next install may get a new name (like `myserver-1`).
- **A Cloudflare tunnel and its hostnames**, if the "Your own domain" access was tried: delete them in the Cloudflare
  dashboard.
- Small leftovers, safe to delete: `/var/log/bip-home-backup.log`, and `/tmp/bip-install.*.sh`.

### On the phones and the TV

1. BipPic: **Settings > Sign out of this phone**, then uninstall the app (Android **Settings > Apps > BipPic >
   Uninstall**). Photos on the phone are not touched.
2. BipPlay: uninstall it the same way (phones and TV).
3. **Passkeys**: the passkey made for the test server stays in the phone's password manager (Google Password Manager
   or similar). Delete it there.
4. Tailscale: sign out, or remove the phone/TV from the Tailscale admin page, if the account was only for the test.
5. Optional: turn **Allow from this source** off again for the browser, and **Install unknown apps** off for
   Downloader on the Fire TV.

Then start again at Part A, step 1.

---

## Known rough edges to watch for

Things found while writing this guide. Watch whether they trip the tester, and note it in the table.

- **Two QR codes for your own phone.** The tester connects their own phone with two separate steps (BipPlay QR code,
  then BipPic address + passkey). The "one QR code for photos and videos" only exists for people you invite.
- **Fixed after this guide was first written** (check they stay fixed): the button names on the admin page and in
  `bip invite` (**Join** in BipPlay, **Join with an invite** in BipPic); the address QR code on the BipPic card now
  offers **Sign in with it**; BipPic asks **"Back up this phone?"** before sending anything; Settings has a small
  gear on your initial; **Delete from BipPic for everyone** is now separate and red, below a divider.
- **Tailscale for invited people.** With Tailscale access, the invited person's phone needs the Tailscale app signed
  in to *your* account. With "Home Wi-Fi only", BipPic invites (and so the one-QR-code invite) aren't available at
  all.
- **Kids need an email** to join BipPic ("Create your profile" asks for one). The form suggests a parent's address
  with +name added (like parent+sam@example.org): check the tester understands it.
- **Fire TV install.** The guide gives no short link for Downloader: typing a GitHub address with a remote is slow.
  On "Home Wi-Fi only", the TV's server address also needs the certificate fingerprint typed in by hand.
- **The 8-letter code expires** after a few minutes: a slow TV install may need a second **Make a BipPlay code**.
- **Install time on weak computers**: the first install builds the apps (5-20 minutes, more on old hardware), and
  the memory warnings ("8 GB or more is advised") may worry the tester.
