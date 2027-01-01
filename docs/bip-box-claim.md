# Bip Box ownership transport — development pilot

An explicitly authorized local user may start a 10-minute listener using a
privately enrolled device directory, on a selected existing RFC1918 IPv4
LAN interface (between /16 and /30). No service is started automatically,
no ports are opened on the router, and nothing is installed as root.

On an isolated QA computer with the distribution python3-zeroconf package
already installed, and a unique development identity created offline:

    python3 box/os/claim_service.py --device-dir /private/unit/device --interface eth0 --arm

Replace the directory and interface with the fixture's actual values.
The process refuses root and requires explicit local arming on each launch.
The listener binds one IP, filters on-subnet peers and limits concurrent
connections, connection rate, message size and TLS/read duration. An
on-subnet check is not proof of identity or a substitute for a firewall.
IPv6, Tailscale, public networks and remote setup are intentionally outside
this pilot. The advertised DNS-SD service contains a random device ID and
protocol version only; never trust DNS-SD as authentication.

Scan the private ownership QR; find the matching random device ID via
`_bip-box._tcp.local.`, and verify the SHA-256 fingerprint of the leaf
certificate during the TLS handshake before transmitting any credentials.
The phone must durably store a separately generated owner secret before
claim. Send one newline-terminated ASCII JSON object (at most 512 bytes):
CLAIM has exactly op/device/claim/owner; STATUS exactly op/device/owner.
Only CLAIM while unclaimed and within the armed session can change ownership.
STATUS is authenticated but read-only. No installer, shell, reset, or admin
capability exists. The advertisement is withdrawn after claim or expiry;
the listener remains available for authenticated status until the local
session ends. After a lost reply, retry STATUS at the previously verified
endpoint with the same owner secret. Restart requires explicit local arming;
a claimed device cannot be claimed again. DHCP change after a successful
claim needs a separate authenticated reconnection/recovery design.

Unit tests use private temporary identities and loopback sockets. The CI
runs a real DNS-SD round trip bound to loopback using the distro package.
The generic VM stages the listener as code only, without identity, dependency,
autostart or an open network listener. Physical appliance activation, Android
secure credential persistence, first boot and authorized installation remain
separate gates. Never use the development firmware label or artifact in
production.
