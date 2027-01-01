#!/usr/bin/env bash
# Verify the wizard without root, installing dependencies, or touching services.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
# Tests deliberately use fixtures and temp directories, not the configured server.
unset BIP_HOME BIP_WEB_BIP BIP_WEB_DATA BIP_WEB_SOCK
python3 -m unittest discover -s web/tests -v
python3 tests/test_desktop_launcher.py
PYTHONPATH=desktop python3 tests/test_lan_pairing.py
PYTHONPATH=desktop python3 tests/test_headless.py
PYTHONPATH=box/os python3 tests/test_bip_os_identity.py
PYTHONPATH=box/os python3 tests/test_bip_box_claim.py
PYTHONPATH=box/os python3 tests/test_bip_box_first_boot.py
python3 tests/test_bip_os_image.py
python3 tests/test_bip_os_usb.py
node web/tests/ui-smoke.cjs
for test in desktop-policy phone-health phone-prepare web-local; do
  bash "tests/$test.sh"
done
echo "Isolated setup checks passed. Full clean-machine installation is still required."
