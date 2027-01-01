#!/bin/sh
# Runs ONLY in the offline guestfs appliance chroot on the new file image.
set -eu
. /etc/os-release
test "$ID" = ubuntu && test "$VERSION_ID" = 24.04
test "$(dpkg --print-architecture)" = amd64
test -f /opt/bip-os/SHA256SUMS
test ! -e /opt/bip-home
test ! -e /var/lib/bip-os
(cd /opt/bip-os; sha256sum --check --strict SHA256SUMS)
# No cloud metadata / public or private remote provisioning in this pilot.
mkdir -p /etc/cloud /etc/systemd/system/multi-user.target.wants
touch /etc/cloud/cloud-init.disabled
for unit in cloud-init-local.service cloud-init.service cloud-init-network.service cloud-config.service cloud-final.service cloud-init.target ssh.service ssh.socket sshd.service getty@tty1.service serial-getty@ttyS0.service; do
  ln -sfn /dev/null "/etc/systemd/system/$unit"
done
# Vendor default accounts must not have usable passwords; lock root and
# any default interactive accounts (if cloud-init's default user exists).
passwd -l root
awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1}' /etc/passwd | while read -r account; do passwd -l "$account"; done
# No inherited host keys, authorized keys or cloned machine identity.
find /etc/ssh -maxdepth 1 -type f -name 'ssh_host_*' -delete
test ! -s /root/.ssh/authorized_keys
for home in /home/*; do test ! -s "$home/.ssh/authorized_keys"; done
truncate -s 0 /etc/machine-id
printf '%s\n' 'Bip OS development VM — not a production appliance' > /etc/issue
printf '%s\n' 'bip-os-dev' > /etc/hostname
chmod 0755 /opt/bip-os/boot-check.sh
install -m 0644 /opt/bip-os/bip-os-boot-check.service /etc/systemd/system/bip-os-boot-check.service
ln -s ../bip-os-boot-check.service /etc/systemd/system/multi-user.target.wants/bip-os-boot-check.service
