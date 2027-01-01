# Bip OS — appliance platform and secure enrollment milestone

Bip OS is a proposed Bip Home appliance distribution, not a new kernel.
Use Ubuntu Server 24.04 LTS as the initial **pinned development baseline**,
without changing the real distribution identity used by package managers.
Start with amd64 mini-PCs and a disposable x86-64 VM, then validate a separate
hardware-specific arm64 image for Raspberry Pi. Retain vendor kernel,
driver and distribution security updates. No desktop UI is required on the
server. BipPlay and BipPic already provide the user-facing controls.

## Product forms

- **Bip Home software**: install on an existing supported Linux computer
  with the desktop or headless installer. Do not reimage its disks.
- **Bip OS image**: bootable appliance image for a dedicated machine.
  The [development VM workflow](bip-os-vm.md) builds a generic, unsigned QA image; its real boot acceptance is required before claiming a successful build. It is not a USB installer. Physical image writing is destructive to the selected
  target; require an explicit, independently verified disk selection.
- **Bip Home Box**: a physical mini-PC or other validated board with
  Bip OS preinstalled, unique ownership label supplied privately, Ethernet
  and power. The same Bip apps manage it, with no separate Bip Connect app.

Both use the same Bip Home platform, application services, and future circle
permissions model. The user is never required to purchase a domain or use
a shared Bip infrastructure.

## Proposed customer experience

1. Connect power and Ethernet to the home router; the box receives DHCP.
2. Open BipPlay or BipPic -> Set up a new Bip Home -> Find my Bip Box.
   The app finds candidates by local-link DNS-SD; this is not authentication.
3. Scan the private ownership QR from the device packaging (or a privately
   produced DIY enrollment label). Match the random device ID and verify
   the **pinned TLS certificate** before transmitting any secret.
4. The app generates and securely stores a separate random owner secret
   **before** sending a claim. The first claim becomes persistent. If a
   reply is lost, the owner secret verifies status without reusing the
   printed claim. If a device was already claimed, refuse new ownership.
5. After verified ownership and an explicit review, invoke only the fixed
   local installation wizard. Choose apps, create the household and invite
   devices. No arbitrary root commands or remote sudo password.
6. Home Wi-Fi is the default. Tailscale and a domain are optional later.

Steps 2, 3 (phone UI), and 5 require integration. This milestone implements
the offline identity provisioning and persistent claim core only. There is
no ownership boot service, multicast advertisement, actual phone client, or privileged
network endpoint in this change. The old Box cloud-init files remain a
separate legacy workflow; do not use their HTTP setup or moving-branch
download as the base for the secure image.

## Offline per-unit enrollment (fixture only)

On an isolated manufacturing workstation, with Python and OpenSSL, run:

    python3 box/os/identity.py /absolute/new-private-unit-folder

Add `--qr` with locally installed qrencode to render a printable PNG.
This command writes only a **new private directory**. Never use the generated
development keys as production credentials. There are two subdirectories:

- `device/`: a unique per-unit development enrollment certificate/key and
  persistent ownership state, for one unit only. Contains the hash of the
  high-entropy claim, not the raw claim. The pilot uses a 730-day certificate
  lifetime; production certificate expiry/rotation and device time are
  release gates. Protect the private key, enforce file ownership and mode,
  and never clone a personalized image.
- `private-owner-label/`: a private text QR payload (optional PNG).
  Give this only to the intended owner; do not copy it into the device's
  public image or publish it in GitHub artifacts. Restrict manufacturing
  access, use protected packaging, and securely dispose of redundant copies
  according to a defined policy.

The public image must contain **no personalized identity, claim material,
user data, server address, owner secret or universal password**. Personalize
per-device after copying the generic image; never publish the personalized
image. The QR has no fixed IP address, so it can match the discovered device
after DHCP changes.

## Security and recovery contract

- A discovery record contains only protocol version and a random device ID.
  Endpoints and metadata are untrusted until the label-pinned TLS handshake.
- Local-link claim window: 10 minutes in the fixture. A real service must
  arm only in a trusted first-boot/physical-recovery lifecycle, restrict
  its LAN interface, set timeouts and rate limits, stop advertising on
  successful claim/expiry, and not launch on already-owned images.
- Claim persistence is atomic and serialized; there is no reset endpoint.
  Only local authorized recovery may re-enroll. Do not automatically erase
  user data or replace owners upon power loss. Ownership and installation
  completion are distinct states: a claim never implies media health or
  grants access to the installation wizard in this prototype.
- Owner proof uses an independently generated 256-bit secret; ciphertext
  on the wire, hashed at rest. Future app storage must use Android Keystore
  protected encryption and persist before claim. Recovery after losing the
  owner device requires an explicitly authorized physical recovery design.
- No arbitrary command execution and no server password in the app. The
  claim core accepts only CLAIM and STATUS, with exact field sets.
- No automatic network service is installed or started by the prototype.
  Future systemd service should run under a dedicated unprivileged account;
  privileged operations via the existing allowlisted root helper only.
- Use signed, pinned vendor base image and dependencies. Pin and independently
  verify signed Bip releases, stage updates with health checks and rollback,
  preserve household data, and retain local offline access if the network
  or update source fails. No `curl | bash` from a moving branch at boot.

## Image acceptance gates

The machine-readable `profile.json` pins the dated vendor image, digest and signing fingerprint and labels the profile non-release. See [VM build and acceptance](bip-os-vm.md). Remaining gates:

- Verify the pinned vendor image against its signed manifest on every build.
- Complete the disposable amd64 VM build and isolated boot test. The committed development payload is staged, not installed or signed. Sign and independently verify the actual Bip release payload and image before distribution.
- Boot clean disposable VM with per-unit fixture personalization; verify
  DHCP discovery, multiple devices, spoofed advertisements, certificate
  mismatch, expired code, replay, disconnected phone and restart recovery.
- Connect the authenticated owner to the existing loopback setup; verify
  full real BipPlay/BipPic install, health gates, owner/guest role boundaries,
  LAN offline usability, backup and update rollback.
- Verify real phone/TV and hardware, then separately validate arm64 boot,
  storage and power-loss behavior. Publish only after signing and acceptance.

`tests/test_bip_os_identity.py` uses generated temporary identities and a
TLS loopback fixture. The fixture checks pin mismatch before transmitting
secrets, replay, concurrent claim, lost-reply recovery, persistence, claim
expiration, minimal discovery metadata and strict protocol. It does not
start a LAN service, write a boot image or install anything.

## PC or mini-PC bootable USB

The [USB installer development workflow](bip-os-usb.md) builds a hybrid x86-64 ISO on disposable CI from a separately pinned and signed Ubuntu Server installation ISO. It uses the interactive installer and stages the unsigned Bip setup package for inspection only; there is no unattended disk selection or automatic service installation. Real hardware and full installation are separate release gates.
