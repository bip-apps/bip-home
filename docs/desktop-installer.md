# Bip Home graphical installer — development pilot

## For somebody with a Debian or Ubuntu desktop

1. Obtain the verified `bip-home-setup_..._all.deb` package. Verify the
   SHA-256 supplied through a separately trusted release channel. Final
   release signing is still required; do not treat the adjacent checksum as
   a trust anchor.
2. Open the package using the distribution's software installer (or have the
   computer administrator install it). The package places only program,
   launcher and Polkit policy files; its dependency packages may also be
   installed. It has no maintainer scripts and does not start Bip Home.
3. Open **Bip Home Setup** in the desktop app menu. The initial checks are
   read-only. A healthy 64-bit systemd host with 4 GiB RAM and 40 GiB free at
   /opt is the pilot minimum; media capacity is additional.
4. If Docker is absent, click **Install Docker dependencies** and approve
   the administrator dialog. The helper uses the existing signed APT
   repositories, checks Docker Engine 28+ and Compose 2.20+ availability,
   rejects existing container-engine installations/data, simulates package
   changes and refuses package removal/upgrades in the simulation. It never
   adds a repository, keys, users or Docker group membership, runs the
   convenience curl-to-shell script, changes SSH configuration or changes the
   router. Docker's own package may start the service and configure local
   networking. Systems with an already working compatible Docker can skip this.
5. Choose **On my phone** for direct home Wi-Fi setup, or **On this computer**
   when the network is unavailable. The advanced SSH option remains available. Click **Prepare
   Bip Home** and approve the operating system's administrator prompt. Password
   entry belongs to the operating system, not the launcher. Only a fixed,
   root-owned helper is authorized. No arbitrary shell command is accepted.
6. The existing graphical wizard starts at 127.0.0.1:8090 after collision,
   local Docker, resource and port checks. Open its one-time local URL, or
   privately scan its ten-minute QR code in the matching development version
   of BipPlay/BipPic. Confirm it came from your own computer. No SSH login or
   administrator password is sent from the phone. Keep the launcher open. The wizard installs the selected media services
   after explicit approval and checks their health. The completed installation
   remains at /opt/bip-home; closing/uninstalling the launcher does not remove
   media, services or configuration.
7. If the preparation succeeded but app installation is incomplete, relaunch
   the installer and choose Continue setup. An unrecognized preexisting
   directory is refused. This pilot has no destructive cleanup or rollback.

The direct phone path is a development pilot, not a public release. It uses a
temporary TLS listener on an unambiguous private IPv4 interface, a QR-pinned
ephemeral certificate, single-use 256-bit claim, and a distinct 256-bit session
bound to the phone's source address. Only the loopback wizard on port 8090 can
be reached. The claim expires after 10 minutes, the session after 30 minutes;
closing or refreshing the launcher revokes it. The phone opens a loopback
browser page over the tunnel. Keep both devices on the same trusted home Wi-Fi.
If the network blocks direct access, finish on the computer. No router or
firewall opening is performed; the direct pilot does not support Tailscale,
public IPv4, IPv6 or network changes during pairing.

For a computer with no screen, use the matching [terminal-only headless setup](headless-installer.md).
A new computer without an OS or trusted administrator access needs a prepared installation image. The advanced SSH path uses existing SSH authentication.
This is not a Windows installer. Approve the OS administrator prompt on the
computer itself; do not send administrator passwords to the phone.

Docker 28 or newer is intentionally required because earlier engines can expose
a localhost-published port to other hosts on the same layer-2 network
(https://docs.docker.com/engine/network/port-publishing/).

## Build and verification

`tools/build-desktop-deb.sh COMMIT /absolute/output/folder` builds the package
from an exact version-control commit, with deterministic timestamps and
root-owned files. No package installation takes place during the build.
`python3 tests/test_desktop_launcher.py` and `bash tests/desktop-policy.sh`
exercise routing, parsing, dependency plans and local-only token policy without
root or real service changes. The LAN bridge fixtures additionally check certificate pinning, replay, expiry, closure, unauthorized requests and GET/POST relay. The launcher supports a non-mutating
`--smoke` flag to open and close the window under a virtual display.

The package is not ready for public distribution until a full clean-machine
installation, native desktop authentication-agent test, dependency/recovery
test, app pairing and signed release verification have succeeded. The wizard
still fetches downstream app/container dependencies; those require a release
supply-chain review.

## Isolated acceptance checks (not a completed real installation)

From the development checkout, run `bash tools/check-setup.sh` on Linux with
Python 3 and Node.js. The automated workflow runs these checks and builds
and opens the shipped launcher on a disposable Ubuntu 24.04 runner. Neither
the script nor CI installs Bip Home, starts Docker or publishes releases.
The HTTP integration test starts the actual admin server and runner in
separate unprivileged processes, connected over their Unix socket, with a
temporary fixture CLI. It covers token reuse, password setup, authentication,
CSRF and origin enforcement, invalid input, concurrent installation refusal,
health-check failure and retry, private pairing output, LAN-first service
catalog and helper outage. Fixture success is not real media-service health.

### Mandatory clean-machine release acceptance

Use a separate disposable Ubuntu 24.04 desktop VM (64-bit; 8 GiB RAM
recommended, at least 50 GiB available), with no existing Bip Home data or
container engine. Never run this test on a household/production server.
Verify the exact candidate package checksum from a trusted channel. Use
synthetic accounts, a test LAN without real devices, and no production secrets.

- [ ] Open the package in the desktop software installer; open Bip Home Setup.
- [ ] Confirm the initial checks are read-only. Approve Docker dependency
  installation through the native administrator dialog; verify versions and
  check there are no unintended package changes.
- [ ] Choose On this computer. Approve preparation; verify the setup listener
  is loopback-only and reject reuse of the expired or consumed setup token.
- [ ] In a separate fresh snapshot choose On my phone, scan from a physical Android phone, confirm identity, and verify pairing, expiry, network failure and close/retry without touching existing data.
- [ ] Set an administrator password, select both apps and choose home Wi-Fi.
  Verify actual service health and confirm the wizard never reports success
  before both selected services are healthy.
- [ ] In a separate disposable snapshot, induce a setup failure, verify
  the error is understandable and retry through the launcher without losing data.
- [ ] Pair a clean phone and TV with short-lived invites; verify LAN routing,
  certificate validation, offline access and restart recovery. Check that
  no family data or endpoint is embedded in public APKs.
- [ ] Verify public/family update separation, signed release artifacts, and
  website download links. Record the exact commits, checksums and observations
  before approving public distribution.
