#!/usr/bin/env bash
# Build only from a committed tree, no network and no package installation.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
rev="$(git rev-parse --verify "${1:-HEAD}^{commit}")"
out="${2:?usage: tools/build-desktop-deb.sh COMMIT ABSOLUTE_OUTPUT_DIRECTORY}"
[ "${out:0:1}" = / ] && [ -d "$out" ] || { echo "Choose an existing absolute output directory."; exit 2; }
ver="$(git show "$rev:VERSION" | tr -d '\r\n')~desktop1+git${rev:0:12}"
name="bip-home-setup_${ver}_all.deb"
[ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] && [ ! -e "$out/$name.sha256" ] && [ ! -L "$out/$name.sha256" ] || { echo "Output already exists."; exit 1; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$work/source" "$work/pkg/DEBIAN"
git archive --format=tar "$rev" desktop install.sh bin lib web VERSION LICENSE | tar -xf - -C "$work/source"
src="$work/source"; pkg="$work/pkg"
install -d -m 755 "$pkg/usr/bin" "$pkg/usr/lib/bip-home-setup/payload" "$pkg/usr/share/applications" "$pkg/usr/share/polkit-1/actions" "$pkg/usr/share/icons/hicolor/scalable/apps" "$pkg/usr/share/doc/bip-home-setup"
install -m 755 "$src/desktop/launcher.py" "$pkg/usr/bin/bip-home-setup"
install -m 755 "$src/desktop/headless.py" "$pkg/usr/bin/bip-home-headless"
install -m 644 "$src/desktop/setup_common.py" "$pkg/usr/lib/bip-home-setup/setup_common.py"
for file in prepare prepare-root; do install -m 755 "$src/desktop/$file" "$pkg/usr/lib/bip-home-setup/$file"; done
install -m 644 "$src/desktop/dependencies.sh" "$pkg/usr/lib/bip-home-setup/dependencies.sh"
install -m 644 "$src/desktop/lan_pairing.py" "$pkg/usr/lib/bip-home-setup/lan_pairing.py"
install -m 644 "$src/desktop/bip-home-setup.desktop" "$pkg/usr/share/applications/"
install -m 644 "$src/desktop/org.bipapps.home.setup.policy" "$pkg/usr/share/polkit-1/actions/"
install -m 644 "$src/desktop/bip-home-setup.svg" "$pkg/usr/share/icons/hicolor/scalable/apps/"
install -m 644 "$src/LICENSE" "$pkg/usr/share/doc/bip-home-setup/copyright"
cp -R "$src/install.sh" "$src/bin" "$src/lib" "$src/web" "$src/VERSION" "$pkg/usr/lib/bip-home-setup/payload/"
# A package installation only places files, never runs the embedded installer.
find "$pkg" -type d -exec chmod 755 {} +
find "$pkg/usr/lib/bip-home-setup/payload" -type f -exec chmod 644 {} +
chmod 755 "$pkg/usr/lib/bip-home-setup/payload/install.sh" "$pkg/usr/lib/bip-home-setup/payload/bin/bip"
cat > "$pkg/DEBIAN/control" <<CONTROL
Package: bip-home-setup
Version: $ver
Section: net
Priority: optional
Architecture: all
Maintainer: Bip Labs <maintainers@bip-apps.invalid>
Depends: python3, sudo, qrencode, git, curl, openssl, iproute2, ca-certificates, util-linux
Recommends: python3-tk, pkexec, xdg-utils
Description: Bip Home graphical and terminal setup (development pilot)
 Prepare a new Bip Home on a supported Debian or Ubuntu computer.
 Local setup is authorized by an administrator only after launching the app.
 No package maintainer scripts, SSH server installation, or automatic service setup.
CONTROL
export SOURCE_DATE_EPOCH="$(git show -s --format=%ct "$rev")"
find "$pkg" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
dpkg-deb --root-owner-group --build "$pkg" "$out/$name"
(cd "$out"; sha256sum "$name" > "$name.sha256")
printf 'Built commit %s\n' "$rev"
cat "$out/$name.sha256"
