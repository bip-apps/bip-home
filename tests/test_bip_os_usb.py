import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location("usb_config", ROOT/"box/os/usb-config.py")
usb=importlib.util.module_from_spec(spec)
spec.loader.exec_module(usb)

class UsbTests(unittest.TestCase):
    def test_menu_preserves_vendor_and_manual_selection(self):
        vendor="set timeout=30\nmenuentry 'Ubuntu' {\nlinux /casper/vmlinuz ---\ninitrd /casper/initrd\n}\n"
        menu=usb.menu(vendor,"a"*40)
        self.assertIn("BIP_OS_USB_MENU "+"a"*40,menu)
        self.assertIn("manual disk selection",menu)
        self.assertIn(vendor,menu)
        self.assertTrue(menu.rstrip().endswith("set timeout=-1"))
        self.assertNotIn("autoinstall",menu)
        self.assertNotIn("ds=nocloud",menu)
        with self.assertRaises(ValueError): usb.menu(vendor.replace("vmlinuz ---","vmlinuz autoinstall ---"),"a"*40)

    def test_manifest_update(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp); (p/"README.md").write_bytes(b"fixture")
            original="0"*32+"  ./boot/grub/grub.cfg\n"+"1"*32+"  ./casper/vmlinuz\n"
            result=usb.media_manifest(original,b"menu",p)
            self.assertIn(hashlib.md5(b"menu").hexdigest()+"  ./boot/grub/grub.cfg",result)
            self.assertIn("1"*32+"  ./casper/vmlinuz",result)
            self.assertIn(hashlib.md5(b"fixture").hexdigest()+"  ./bip/README.md",result)
            with self.assertRaises(ValueError): usb.media_manifest("1"*32+"  ./casper/vmlinuz\n",b"menu",p)

    def test_explicit_profile(self):
        p=json.loads((ROOT/"box/os/usb-profile.json").read_text())
        for k in ("unattended_install","physical_disk_write","payload_installed","public_release"):
            self.assertIs(p[k],False)
        self.assertEqual(p["vendor_signing_fingerprint"],"843938DF228D22F7B3742BC0D94AA3F0EFE21092")
        self.assertRegex(p["vendor_sha256"],r"^[0-9a-f]{64}$")

    def test_serial_installer_readiness(self):
        console_spec=importlib.util.spec_from_file_location("usb_console", ROOT/"box/os/usb-console.py")
        console=importlib.util.module_from_spec(console_spec)
        console_spec.loader.exec_module(console)
        boot="Ubuntu 24.04.5 LTS ubuntu-server ttyS0\nconnecting...\nwaiting for cloud-init..."
        self.assertFalse(console.installer_ready(boot))
        screen=boot+"\nAs the installer is running on a serial console, it has started in basic mode.\n"
        self.assertFalse(console.installer_ready(screen+"[ Continue in rich mode > ]"))
        self.assertTrue(console.installer_ready(screen+"\x1b[32m[ Continue in rich mode > ]\x1b[0m\n[ Continue in basic mode > ]"))
        self.assertFalse(console.installer_ready("[ Continue in rich mode > ] [ Continue in basic mode > ]"))

    def test_refuse_on_server(self):
        env=dict(os.environ)
        env.pop("GITHUB_ACTIONS",None)
        env.pop("RUNNER_OS",None)
        with tempfile.TemporaryDirectory() as tmp:
            target=Path(tmp)/"never"
            for script in ("tools/build-bip-os-usb.sh","tools/test-bip-os-usb-boot.sh"):
                subprocess.run(["bash","-n",str(ROOT/script)],check=True)
                r=subprocess.run(["bash",str(ROOT/script),str(target)],env=env,capture_output=True)
                self.assertNotEqual(r.returncode,0)
                self.assertIn(b"disposable",r.stderr)
                self.assertFalse(target.exists())

if __name__=="__main__":
    unittest.main(verbosity=2)
