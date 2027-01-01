"""First-boot ownership lifecycle for explicitly pre-enrolled Bip Box units.

This pilot does not install, enable, or start any systemd unit. Provision a
specific device and authorize one local activation window before enabling
the separate service on a dedicated QA appliance.
"""
import argparse
from contextlib import contextmanager
import fcntl
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import stat
import subprocess
import time

from identity import Ownership, private_write, sync_dir
from claim_service import ClaimListener, lan_address

STATE = Path("/var/lib/bip-box")
PORT = 8478
NETWORK_WAIT = 120
NAME = re.compile(r"[0-9a-f]{32}")


class Activation:
    """One durable local arm token, never recreated by automatic first boot."""
    def __init__(self, state):
        self.path = Path(state)
        mode = self.path.stat()
        if self.path.is_symlink() or not stat.S_ISDIR(mode.st_mode) or stat.S_IMODE(mode.st_mode) & 0o077:
            raise ValueError("First-boot state directory must be private")
        if mode.st_uid != os.geteuid():
            raise ValueError("First-boot state must belong to the unprivileged service account")
        self.armfile = self.path / "arm.json"
        self.lockfile = self.path / "lifecycle.lock"

    @contextmanager
    def locked(self):
        fd = os.open(self.lockfile, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield
        finally:
            os.close(fd)

    def read(self):
        fd = os.open(self.armfile, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "r", encoding="utf-8") as inp:
            info = os.fstat(inp.fileno())
            if (info.st_uid != os.geteuid() or not stat.S_ISREG(info.st_mode)
                    or stat.S_IMODE(info.st_mode) & 0o077 or info.st_size > 512):
                raise ValueError("Invalid activation marker")
            record = json.load(inp)
        if (not isinstance(record, dict) or set(record) != {"version","device_id","nonce"}
                or type(record["version"]) is not int or record["version"] != 1
                or not isinstance(record["device_id"], str) or not NAME.fullmatch(record["device_id"])
                or not isinstance(record["nonce"],str) or not NAME.fullmatch(record["nonce"])):
            raise ValueError("Invalid activation marker")
        return record

    def arm(self, box):
        with self.locked():
            meta = box.metadata()
            if meta is None:
                raise ValueError("Only an unclaimed identity may be armed")
            record = dict(version=1, device_id=meta["id"], nonce=secrets.token_hex(16))
            private_write(self.armfile, json.dumps(record, separators=(",", ":"))+"\n")
            sync_dir(self.path)

    def check(self, box):
        with self.locked():
            record = self.read()
            meta=box.metadata()
            if meta is None or meta["id"] != record["device_id"]:
                raise ValueError("Activation marker does not match an unclaimed device")
            return record["nonce"]

    def consume(self, box, expected_nonce):
        """After a listener is bound (but before publication), spend the arm."""
        with self.locked():
            record = self.read()
            meta = box.metadata()
            if (meta is None or meta["id"] != record["device_id"]
                    or record["nonce"] != expected_nonce):
                raise ValueError("Activation marker changed or device already owned")
            spent = self.path / ("spent-" + record["nonce"] + ".json")
            if spent.exists() or spent.is_symlink():
                raise ValueError("Activation token already spent")
            os.rename(self.armfile, spent)
            sync_dir(self.path)


def select_lan(configured=None):
    """Select one eligible private LAN interface, never guess between multiple."""
    if configured:
        return lan_address(configured)
    adapters=json.loads(subprocess.check_output(["ip","-j","-4","addr","show"],timeout=4))
    candidates=[]
    for a in adapters:
        name=a.get("ifname","")
        # Only physical Ethernet in the automatic path; exclude loopback,
        # VPN, virtual bridges, and WLAN until hardware-specific validation.
        if not re.fullmatch(r"(eth|en)[a-zA-Z0-9_.-]{0,12}",name):
            continue
        # A real device-backed Ethernet NIC (including virtio in QA), not
        # a bridge or container interface named to look like an Ethernet NIC.
        if not (Path("/sys/class/net")/name/"device").exists():
            continue
        try:
            candidates.append(lan_address(name))
        except ValueError:
            pass
    if len(candidates)!=1:
        raise ValueError("Exactly one eligible Ethernet LAN is required")
    return candidates[0]


def wait_for_lan(configured=None, seconds=NETWORK_WAIT, clock=time.monotonic, sleep=time.sleep):
    deadline=clock()+seconds
    while clock()<deadline:
        try:
            return select_lan(configured)
        except (ValueError,OSError,subprocess.SubprocessError):
            sleep(min(3,max(0,deadline-clock())))
    raise TimeoutError("No unambiguous LAN; marker remains unspent")


def start(state, configured=None, *, listener=ClaimListener, wait=wait_for_lan):
    lifecycle=Activation(state)
    # Validate the marker before probing the network. The Ownership object
    # is recreated after DHCP wait so its ten-minute window starts at arming.
    box=Ownership(Path(state)/"device")
    nonce=lifecycle.check(box)
    lan=wait(configured)
    box=Ownership(Path(state)/"device")
    service=listener(box,lan,port=PORT)
    try:
        lifecycle.consume(box,nonce)
    except BaseException:
        service.listener.close()
        raise
    # The marker is consumed before discovery or any accepted connection.
    # If the process dies now, local rearm is required; never rearm on restart.
    service.run()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("action",choices=("arm","start"))
    p.add_argument("--state-dir",type=Path,default=STATE)
    p.add_argument("--interface")
    p.add_argument("--confirm-local",action="store_true")
    args=p.parse_args()
    if os.geteuid()==0:
        p.error("Use the dedicated unprivileged device service account, not root")
    try:
        if args.action=="arm":
            if not args.confirm_local:
                p.error("Explicit local authorization required")
            Activation(args.state_dir).arm(Ownership(args.state_dir/"device"))
            print("One first-boot activation window authorized; no listener started.")
        else:
            start(args.state_dir,args.interface)
            print("First-boot activation window ended.")
    except (OSError,ValueError,ImportError,subprocess.SubprocessError):
        p.exit(1,"First-boot activation not started or ended. Check local state and LAN; no installer was run.\n")


if __name__=="__main__":
    main()
