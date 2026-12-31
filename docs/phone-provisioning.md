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

## Next release gate: actual provisioning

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
