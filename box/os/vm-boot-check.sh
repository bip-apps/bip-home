#!/bin/sh
# Read-only guest acceptance, no network or installation. Writes only a marker
# to the virtual console. Does not claim ownership or grant access.
set -eu
. /etc/os-release
test "$ID" = ubuntu && test "$VERSION_ID" = 24.04
test "$(dpkg --print-architecture)" = amd64
test -f /etc/cloud/cloud-init.disabled
for unit in ssh.service ssh.socket sshd.service cloud-init-local.service cloud-init.service cloud-init-network.service cloud-config.service cloud-final.service; do
    test "$(readlink "/etc/systemd/system/$unit")" = /dev/null
    if systemctl is-active --quiet "$unit"; then exit 1; fi
done
test ! -e /var/lib/bip-os
test ! -e /opt/bip-home
test -s /etc/machine-id
if dpkg-query -W -f='${Status}' bip-home-setup 2>/dev/null | grep -q 'install ok installed'; then exit 1; fi
(cd /opt/bip-os; sha256sum --check --strict SHA256SUMS)
rev="$(python3 -c 'import json; p=json.load(open("/opt/bip-os/build.json")); assert p["stage"]=="UNSIGNED-DEVELOPMENT-VM" and not p["personalized"] and not p["payload_installed"]; print(p["source_commit"])')"
printf 'BIP_OS_BOOT_OK %s\n' "$rev"
# The test harness observes the virtual serial port even when /dev/console
# resolves to VGA. The journal retains the same evidence.
if [ -c /dev/ttyS0 ]; then printf 'BIP_OS_BOOT_OK %s\n' "$rev" > /dev/ttyS0; fi
