# Bip Home phone provisioning — development pilot

Bip Connect is included in BipPlay and BipPic. Owners can choose **Set up a new Bip Home** on a phone.
TVs remain clients; no SSH credentials are collected by TV builds.

## Supported pilot

- A Linux PC or server with existing SSH password authentication, a non-root account, and an ECDSA P-256 SSH server key.
- Same private IPv4 network, or an already configured Tailscale IPv4 address. No domain required.
- The server owner downloads and reviews the installer from the matching development branch, then runs
  `bash install.sh --phone-code` at its trusted console. This mode does not install packages, use sudo,
  alter SSH, make network probes, or write an installation directory.
- The code contains the address and port plus the SHA-256 fingerprint of the actual public SSH host key.
  It contains no password or token. QR rendering is optional when qrencode is already installed; otherwise paste the code.
  To select a local interface or a nondefault SSH port, set `BIP_PHONE_HOST` or `BIP_PHONE_PORT` explicitly.
- Scan or paste that code inside the phone's setup dialog. Confirm it came from a trusted computer; no
  network-discovered name, arbitrary QR from a website, or unverified SSH host is sufficient.
- Enter an existing non-root SSH username and login password. The JSch client enforces the QR fingerprint
  before password authentication, never auto-accepts a host key, restricts addresses and uses a single
  fixed read-only command. It checks OS, CPU architecture, memory, free space at /opt, whether Docker is
  present and whether the standard Bip Home installation path already exists. It does not prove sudo
  eligibility, full storage readiness, or that all app ports are available. It never installs anything.
- Password state is not saved; temporary byte arrays are cleared and the SSH connection closes. The JVM
  and SSH library may make transient in-memory copies; this is not a promise of perfect memory erasure.
  The pilot does not record raw SSH logs or expose remote output in the UI.

## Original release gates (partially implemented by the second pilot below)

1. Verify a release bundle against a trusted signing key or a manifest hash embedded in the signed APK.
   Do not execute a changing branch, pipe a network download into a privileged shell, or trust hashes
   delivered only by the same untrusted network endpoint.
2. Present target, version, app selection, storage, ports, existing installations, and actions for owner
   confirmation. Stop on collisions/existing data; upgrades use a separate backup/rollback path.
3. Request only the necessary privileged action through verified SSH after explicit approval; do not
   persist sudo credentials, enable passwordless sudo, alter SSH policy, or expose router ports.
4. Run a resumable, bounded provisioning job; verify actual service health before showing success.
5. Bootstrap the phone with a one-time proof of server identity; issue device-specific, revocable
   credentials. Close SSH and manage Bip Home using scoped endpoints, not a standing root shell.
6. Test key-only SSH, changed/wrong host key, interruptions, failed authorization, offline networks, disk
   shortage, existing services, end-to-end fresh installation and rollback on an isolated machine.

A PC without SSH still needs a trusted first local action (graphical launcher or preconfigured image).
The consumer Bip Home Box should use a separate secure automatic onboarding method, not require SSH
knowledge. This pilot does not claim production-ready installation or remote administration.

## Locally authorized phone wizard (second development pilot)

This stage adds a practical installation path without requesting a sudo password
on a phone or creating a passwordless-sudo rule. It is **not** yet a release.

1. On a new, supported Debian/Ubuntu Linux host, prepare working SSH password
   authentication (non-root account), Python, Git, curl, OpenSSL, iproute2,
   systemd and local Docker Engine with Compose 2.20+. The computer must have
   at least 4 GiB RAM and 40 GiB free at /opt; more for BipPic/media.
2. Obtain the complete Bip Home release bundle for a particular commit. Verify
   its SHA-256 against a digest obtained separately through a trusted release
   channel (or verify its signature when release signing is available). Do not
   trust a checksum only from the same untrusted download or run curl | sudo bash.
   The maintainer tool `tools/phone-bundle.sh COMMIT ABSOLUTE_OUTPUT_DIRECTORY`
   produces a deterministic git archive and its checksum. This pilot does not
   yet publish a signed release or pin every downstream image/source dependency.
3. Extract the verified bundle into a trusted local directory. From the
   computer's local console, run `sudo bash install.sh --phone-prepare` once.
   This is the owner's administrator approval. The script refuses existing
   install paths, global CLI/system integration, existing Bip/Immich Docker
   containers/projects/networks/volumes, occupied service ports, remote Docker
   contexts and insufficient resources. It does not install system packages,
   change SSH, or configure router ports. It stages the Bip CLI and starts the
   existing web wizard bound only to 127.0.0.1:8090.
4. Privately scan the one-time phone setup QR in **BipPlay or BipPic > Set up a
   new Bip Home**. Unlike the read-only SSH identity code, the wizard code
   contains a secret one-time 10-minute setup token. Do not send it to others.
   Confirm the SSH fingerprint and enter your existing SSH account. The phone
   verifies the host key before sending credentials and opens only a
   127.0.0.1:8090-to-127.0.0.1:8090 SSH forward; no arbitrary remote command or
   sudo credentials are sent. A busy local port is refused. The app opens the
   wizard in the phone browser at its local loopback address; HTTP inside this
   fixed forward is carried by encrypted SSH. Keep the app's setup dialog open,
   do not enter credentials after the tunnel closes, and close the browser tab
   when finished. The tunnel closes on dialog disposal or after 30 minutes.
   A browser session and browser history are not isolated by the app; this is
   a development pilot on a trusted phone, not a fully hardened embedded browser.
5. Choose the apps, your admin email, timezone, and home Wi-Fi (default), and
   approve installation in the graphical wizard. Installation runs as the
   locally authorized root helper; service health failures return a nonzero
   status and never mark a fresh install complete. The job continues on the
   server if the phone disconnects. There is no automatic destructive rollback:
   inspect failures and existing data before retrying.
6. If setup is incomplete and the code or connection expires, at the trusted
   computer console run `sudo bash install.sh --phone-resume` from the verified
   installer. It only renews a code for an installation marked as
   phone-prepared and not complete; it does not overwrite the installed tree.
   Once configured, manage the server with its normal admin workflow.

**Release gates:** verify a full first installation in a separate clean VM,
including package/image pinning, app onboarding, both network paths, cancellation,
restart/recovery and device/browser behavior. No production server or public
update is changed by these development tests. The full installation still
downloads downstream app/container dependencies; full signed/pinned
dependency release and automatic rollback are not implemented yet.
