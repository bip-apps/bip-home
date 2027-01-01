# Bip Home without a monitor — development preview

For a Debian/Ubuntu server with an existing OS and trusted administrator
account, use the same secure phone-led pilot as the graphical installer.
No X11, Wayland, desktop environment, screen, or keyboard is needed *on the
server*. Access its terminal using your existing trusted SSH client (for
example, from a laptop or phone), or an authorized local console. Verify the
SSH host identity; do not enable password SSH or expose a router port just
for Bip Home.

## One-time preparation

Obtain the matching **verified development** bip-home-setup Debian package
and matching development BipPlay/BipPic APK. Verify the package's expected
SHA-256 through an independent trusted release channel. These are not signed
public releases yet; only test in a disposable clean environment. Do not
install this preview over a household's existing production instance.

From your trusted terminal, install the verified local package using your
OS package manager. For a screenless server, you can omit the optional
graphical dependencies (replace the illustrative filename with the actual
verified package):
    
    sudo apt install --no-install-recommends ./bip-home-setup_VERIFIED_all.deb
    bip-home-headless --check
    bip-home-headless

Run the last command **as a normal administrator user**, not with sudo.
It asks you to explicitly approve preparation before running a fixed,
root-owned helper through the system sudo prompt. If Docker dependencies are
needed, it requests separate confirmation, installs through the existing
signed distribution package repositories and rechecks suitability before
preparing the wizard. The initial package install may install dependencies;
placing the Bip package itself does not start setup or services.

- Keep the terminal private and open. The server outputs a temporary QR
  (when supported by the terminal) and an equivalent pasteable setup code.
- In **BipPlay or BipPic → Set up a new Bip Home**, scan the QR from the
  terminal on a laptop, or paste the code when the terminal is on the phone.
- The matching phone app pins the ephemeral certificate from that QR before
  transmitting the one-time claim. It relays only to the server's local-only
  wizard. The code expires after ten minutes; a claimed connection expires
  after thirty minutes. A closed terminal cannot accept further connections.
- Choose apps, review the installation, and finish in the phone's secure
  setup page. Verify its completion status before closing the terminal.
- If interrupted, re-run the command to resume supported incomplete setup.
  An existing or completed installation is not replaced. Closing the pairing
  connection does not roll back an installation that was already approved.
  Terminal session recording may retain the short-lived code; do not share
  screenshots, terminal logs or the code.

No server password is entered into BipPlay/BipPic. Your trusted SSH client
and the OS sudo prompt still perform their existing authentication. A phone
on the same private IPv4 home network can connect even if the server itself
is wired Ethernet. If your network isolates clients, direct pairing may
fail; use a trusted local console or the advanced existing SSH path. No
router/firewall rule or SSH configuration is changed by this pairing tool.
Do not expose the local wizard as plain HTTP on the network.

## A completely new screenless computer

A blank computer cannot securely install an operating system merely because
an app on the network finds it. It needs a trusted prepared boot image or
preinstallation first. A future Bip Home Box manufacturing/imaging workflow
will provision a unique device identity and random high-entropy owner claim
code. The owner can connect Ethernet/power, discover the box in BipPlay or
BipPic and verify a privately supplied QR with a pinned identity. No universal
password, public installation endpoint, or preconfigured personal server.
Discovery will advertise only non-sensitive metadata, and ownership claim
must be authenticated, expiring/revocable, and restricted to the intended
device. After claim, disable first-boot provisioning until an explicitly
authorized recovery. This secure zero-touch image is **planned, not built**;
the legacy box boot procedure is not equivalent to this new authenticated
workflow.

## Current verification

The development fixture suite exercises read-only checks, no-TTY/root
refusal, cancellation, completed/existing-install protection, dependency
recheck, exact sudo-command and helper-output parsing, no secret in QR
process arguments, and connection closure/expiry. The existing LAN and
wizard fixtures also exercise authentication and relay policy. CI extracts
the package and invokes the headless read-only commands without a display.
A real clean-machine install over SSH and a physical phone are still
required before release. No tests install Bip Home on the production server.
