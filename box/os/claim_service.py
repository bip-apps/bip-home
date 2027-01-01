"""Explicitly armed, unprivileged Bip Box LAN ownership pilot.

DNS-SD is a hint, not trust. No installer, shell, data or privilege endpoint.
The generic image never starts this; only the local device administrator can
launch it using the separately provisioned private device directory.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import ipaddress
import json
import os
import re
import socket
import ssl
import subprocess
import threading
import time

from identity import Ownership, CLAIM_WINDOW

SERVICE = "_bip-box._tcp.local."
PRIVATE = tuple(ipaddress.IPv4Network(x) for x in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))
MAX_LINE = 512
MAX_WORKERS = 4
TIMEOUT = 4


def local_private(ip):
    return isinstance(ip, ipaddress.IPv4Address) and any(ip in n for n in PRIVATE)


def lan_address(interface, address=None):
    if not re.fullmatch(r"[a-zA-Z0-9_.:-]{1,15}", interface):
        raise ValueError("Invalid interface")
    data = json.loads(subprocess.check_output(["ip", "-j", "-4", "addr", "show", "dev", interface],
                                                timeout=4))
    candidates = []
    for adapter in data:
        if adapter.get("ifname") != interface or "UP" not in adapter.get("flags", []):
            continue
        for a in adapter.get("addr_info", []):
            if a.get("family") == "inet" and a.get("scope") == "global":
                value = ipaddress.IPv4Interface(f"{a['local']}/{a['prefixlen']}")
                # Exclude broad routes and /31-/32 tunnel endpoints. Explicit
                # private IPv4 LAN with an ordinary subnet is required.
                if (local_private(value.ip) and 16 <= value.network.prefixlen <= 30
                        and any(value.network.subnet_of(n) for n in PRIVATE)
                        and value.ip not in (value.network.network_address, value.network.broadcast_address)):
                    candidates.append(value)
    if address is not None:
        candidates = [x for x in candidates if str(x.ip) == address]
    if len(candidates) != 1:
        raise ValueError("Select exactly one existing private IPv4 LAN address")
    return candidates[0]


def parse_request(data):
    def pairs(items):
        out = {}
        for k, v in items:
            if k in out:
                raise ValueError("duplicate key")
            out[k] = v
        return out
    if len(data) > MAX_LINE:
        raise ValueError("oversized request")
    value = json.loads(data.decode("ascii"), object_pairs_hook=pairs)
    if not isinstance(value, dict) or any(not isinstance(v, str) for v in value.values()):
        raise ValueError("invalid request")
    return value


def read_line(tls):
    end = time.monotonic() + TIMEOUT
    buf = bytearray()
    while len(buf) <= MAX_LINE:
        remaining = end - time.monotonic()
        if remaining <= 0:
            raise TimeoutError()
        tls.settimeout(remaining)
        chunk = tls.recv(min(128, MAX_LINE + 1 - len(buf)))
        if not chunk:
            raise ValueError("incomplete request")
        buf.extend(chunk)
        if b"\n" in buf:
            line, rest = bytes(buf).split(b"\n", 1)
            if rest or not line or len(line) > MAX_LINE:
                raise ValueError("invalid frame")
            return line
        if len(buf) > MAX_LINE:
            break
    raise ValueError("oversized request")


class Budget:
    """Global token bucket; bounded memory even under address churn."""
    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.last = clock()
        self.tokens = 12.0

    def take(self):
        now = self.clock()
        self.tokens = min(12.0, self.tokens + max(0.0, now - self.last))
        self.last = now
        if self.tokens < 1:
            return False
        self.tokens -= 1
        return True


def discovery_record(meta, address, port):
    ident = meta["id"]
    if meta["v"] != "1" or not re.fullmatch(r"[0-9a-f]{32}", ident):
        raise ValueError("Invalid metadata")
    return dict(type_=SERVICE, name=f"Bip Box {ident}.{SERVICE}",
                addresses=[socket.inet_aton(str(address))], port=port,
                properties={"v": "1", "id": ident},
                server=f"bip-box-{ident}.local.", host_ttl=30, other_ttl=30)


class Advertisement:
    def __init__(self, meta, address, port):
        # Optional OS package python3-zeroconf; deliberately not auto-installed.
        from zeroconf import Zeroconf, IPVersion, ServiceInfo
        self.zc = Zeroconf(interfaces=[str(address)], ip_version=IPVersion.V4Only)
        try:
            self.info = ServiceInfo(**discovery_record(meta, address, port))
            self.zc.register_service(self.info, allow_name_change=False)
        except BaseException:
            self.zc.close()
            raise

    def close(self):
        try:
            self.zc.unregister_service(self.info)
        finally:
            self.zc.close()


class ClaimListener:
    def __init__(self, box, lan, *, port=0, publisher=Advertisement, stop=None, seconds=CLAIM_WINDOW):
        self.box, self.lan, self.publisher = box, lan, publisher
        self.stop = stop or threading.Event()
        self.seconds = seconds
        self.context = box.tls_context()
        self.slots = threading.BoundedSemaphore(MAX_WORKERS)
        self.budget = Budget()
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            self.listener.bind((str(lan.ip), port))
            self.listener.listen(MAX_WORKERS)
            self.listener.settimeout(0.25)
        except BaseException:
            self.listener.close()
            raise
        self.address = self.listener.getsockname()

    def peer_ok(self, ip):
        peer = ipaddress.IPv4Address(ip)
        # A specific bind plus an on-subnet source check is not a firewall;
        # the label-pinned TLS and high entropy claim remain mandatory.
        return (peer in self.lan.network and
                peer not in (self.lan.network.network_address, self.lan.network.broadcast_address))

    def handle(self, raw):
        try:
            with raw:
                raw.settimeout(TIMEOUT)
                with self.context.wrap_socket(raw, server_side=True) as tls:
                    try:
                        request = parse_request(read_line(tls))
                        reply = self.box.request(request)
                    except (ValueError, UnicodeError, OSError):
                        reply = {"ok": False}
                    tls.settimeout(TIMEOUT)
                    tls.sendall((json.dumps(reply, separators=(",", ":")) + "\n").encode("ascii"))
        except (OSError, ssl.SSLError, ValueError):
            pass  # no request contents, credentials or addresses in logs
        finally:
            self.slots.release()

    def run(self):
        advertisement = None
        end = time.monotonic() + self.seconds
        try:
            meta = self.box.metadata()
            if meta is not None:
                advertisement = self.publisher(meta, self.lan.ip, self.address[1])
            with ThreadPoolExecutor(max_workers=MAX_WORKERS) as pool:
                while not self.stop.is_set() and time.monotonic() < end:
                    if advertisement is not None and self.box.metadata() is None:
                        advertisement.close()
                        advertisement = None
                    try:
                        raw, peer = self.listener.accept()
                    except socket.timeout:
                        continue
                    if not self.peer_ok(peer[0]) or not self.budget.take() or not self.slots.acquire(False):
                        raw.close()
                        continue
                    try:
                        pool.submit(self.handle, raw)
                    except BaseException:
                        raw.close()
                        self.slots.release()
                        raise
        finally:
            self.listener.close()
            if advertisement is not None:
                advertisement.close()


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--device-dir", required=True)
    p.add_argument("--interface", required=True)
    p.add_argument("--address", help="Existing address on the selected interface, if multiple")
    p.add_argument("--port", type=int, default=8478)
    p.add_argument("--arm", action="store_true", help="Explicit local authorization of one 10-minute session")
    args = p.parse_args()
    if not args.arm or os.geteuid() == 0 or not 1024 <= args.port <= 65535:
        p.error("An unprivileged user, explicit --arm, and non-privileged port are required")
    try:
        lan = lan_address(args.interface, args.address)
        box = Ownership(args.device_dir)
        server = ClaimListener(box, lan, port=args.port)
        print("Bip Box ownership pilot active for up to 10 minutes. Ctrl+C to stop.", flush=True)
        server.run()
    except KeyboardInterrupt:
        pass
    except (OSError, ValueError, ImportError, subprocess.SubprocessError):
        p.exit(1, "Ownership listener unavailable. Check private device files, LAN interface and python3-zeroconf. No installation was attempted.\n")


if __name__ == "__main__":
    main()
