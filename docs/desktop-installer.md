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
5. Choose **On this computer** (recommended, no SSH required), or **On my
   phone** if an existing SSH account can reach the computer. Click **Prepare
   Bip Home** and approve the operating system's administrator prompt. Password
   entry belongs to the operating system, not the launcher. Only a fixed,
   root-owned helper is authorized. No arbitrary shell command is accepted.
6. The existing graphical wizard starts at 127.0.0.1:8090 after collision,
   local Docker, resource and port checks. Open its one-time local URL, or
   privately scan its ten-minute QR code in BipPlay/BipPic and authenticate with
   the existing SSH account. The wizard installs the selected media services
   after explicit approval and checks their health. The completed installation
   remains at /opt/bip-home; closing/uninstalling the launcher does not remove
   media, services or configuration.
7. If the preparation succeeded but app installation is incomplete, relaunch
   the installer and choose Continue setup. An unrecognized preexisting
   directory is refused. This pilot has no destructive cleanup or rollback.

The default wizard needs no SSH and can be used on the computer itself.
A machine without a graphical desktop still needs trusted local preparation
or a preconfigured Bip Home Box image. The phone path requires already enabled
SSH; the launcher does not weaken SSH authentication or enable it on users'
behalf. It is not a Windows installer.

Docker 28 or newer is intentionally required because earlier engines can expose
a localhost-published port to other hosts on the same layer-2 network
(https://docs.docker.com/engine/network/port-publishing/).

## Build and verification

`tools/build-desktop-deb.sh COMMIT /absolute/output/folder` builds the package
from an exact version-control commit, with deterministic timestamps and
root-owned files. No package installation takes place during the build.
`python3 tests/test_desktop_launcher.py` and `bash tests/desktop-policy.sh`
exercise routing, parsing, dependency plans and local-only token policy without
root or real service changes. The launcher supports a non-mutating
`--smoke` flag to open and close the window under a virtual display.

The package is not ready for public distribution until a full clean-machine
installation, native desktop authentication-agent test, dependency/recovery
test, app pairing and signed release verification have succeeded. The wizard
still fetches downstream app/container dependencies; those require a release
supply-chain review.
