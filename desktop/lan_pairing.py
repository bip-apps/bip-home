"""Temporary, unprivileged LAN pairing bridge for the locally approved wizard.

The QR is a private capability: an ephemeral SHA-256 certificate pin, a
single-use claim secret and a separate one-time web setup token. This is
not a general remote access service. Only 127.0.0.1:8090 is reachable.
"""
import hashlib
import hmac
import ipaddress
import json
import re
import secrets
import select
import socket
import ssl
import subprocess
import tempfile
import threading
import time
from pathlib import Path

PRIVATE = tuple(ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))
TARGET = ("127.0.0.1", 8090)
CLAIM_SECONDS = 600
SESSION_SECONDS = 1800
MAX_CLIENTS = 8
HEX48 = re.compile(r"[0-9a-f]{48}")
HEX64 = re.compile(r"[0-9a-f]{64}")


def select_lan():
    """Use an unambiguous private IPv4 address on the default-route interface."""
    def ip(*argv):
        return json.loads(subprocess.check_output(["/usr/bin/ip", "-j", "-4", *argv], timeout=3))
    routes = ip("route", "show", "default")
    devices = {r["dev"] for r in routes if "dev" in r}
    if len(devices) != 1:
        raise ValueError("Choose setup on this computer; no unique home network was found.")
    addresses = ip("address", "show", "dev", next(iter(devices)))
    choices = []
    for dev in addresses:
        for a in dev.get("addr_info", []):
            if a.get("family") != "inet" or a.get("scope") != "global":
                continue
            address = ipaddress.IPv4Interface(f"{a['local']}/{a['prefixlen']}")
            if any(address.network.subnet_of(n) for n in PRIVATE) and address.network.prefixlen <= 30:
                choices.append(address)
    if len(choices) != 1:
        raise ValueError("Connect to a single private home network or finish on this computer.")
    return choices[0]


def ephemeral_tls():
    # Private temporary files only; the loaded key lives in memory afterwards.
    with tempfile.TemporaryDirectory(prefix="bip-pair-") as temp:
        cert, key = Path(temp) / "cert.pem", Path(temp) / "key.pem"
        subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "ec",
                        "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                        "-days", "1", "-subj", "/CN=Bip Home temporary setup",
                        "-keyout", str(key), "-out", str(cert)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=10)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(cert, key)
        pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    return ctx, pin


def read_line(sock, limit=80):
    """No read-ahead into the forwarded HTTP stream."""
    data = bytearray()
    deadline = time.monotonic() + 4
    while len(data) < limit:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("Pairing timed out")
        sock.settimeout(remaining)
        part = sock.recv(1)
        if part == b"\n":
            return bytes(data)
        if not part:
            break
        data.extend(part)
    raise ValueError("Invalid pairing message")


class PairingBridge:
    """Use start_lan() in the launcher. Constructor supports isolated loopback tests."""
    def __init__(self, address, context, pin, web_token, *, target=TARGET,
                 claim_seconds=CLAIM_SECONDS, session_seconds=SESSION_SECONDS):
        if not HEX48.fullmatch(web_token) or not HEX64.fullmatch(pin):
            raise ValueError("Invalid local wizard authorization")
        self.address, self.context, self.pin = address, context, pin
        self.target = target
        self.claim = secrets.token_hex(32)
        self.session = None
        self.peer = None
        self.deadline = time.monotonic() + claim_seconds
        self.session_seconds = session_seconds
        self.lock = threading.RLock()
        self.closed = threading.Event()
        self.slots = threading.BoundedSemaphore(MAX_CLIENTS)
        self.connections = set()
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            self.listener.bind((str(address.ip), 0))
            self.listener.listen(MAX_CLIENTS)
            self.listener.settimeout(.25)
            self.port = self.listener.getsockname()[1]
            self.code = f"biphome-lan:v1:{address.ip}:{self.port}:{pin}:{self.claim}:{web_token}"
            threading.Thread(target=self._serve, daemon=True).start()
        except BaseException:
            self.listener.close()
            raise

    def _alive(self):
        return not self.closed.is_set() and time.monotonic() < self.deadline

    def _auth(self, line, peer):
        verb, sep, value = line.partition(b" ")
        if not sep or len(value) != 64:
            return None
        with self.lock:
            if not self._alive():
                return None
            if verb == b"CLAIM" and self.claim is not None and hmac.compare_digest(value, self.claim.encode()):
                self.claim = None
                self.code = None
                self.session = secrets.token_hex(32)
                self.peer = peer
                self.deadline = time.monotonic() + self.session_seconds
                return b"OK " + self.session.encode() + b"\n"
            if verb == b"OPEN" and self.session is not None and peer == self.peer and hmac.compare_digest(value, self.session.encode()):
                return b"OK\n"
        return None

    def status(self):
        with self.lock:
            return "connected" if self._alive() and self.session else "waiting" if self._alive() else "closed"

    def _serve(self):
        try:
            while self._alive():
                try:
                    raw, (peer, _) = self.listener.accept()
                except socket.timeout:
                    continue
                if ipaddress.ip_address(peer) not in self.address.network or not self.slots.acquire(blocking=False):
                    raw.close()
                    continue
                with self.lock:
                    if not self._alive():
                        raw.close()
                        self.slots.release()
                        break
                    self.connections.add(raw)
                threading.Thread(target=self._handle, args=(raw, peer), daemon=True).start()
        except OSError:
            pass
        finally:
            self.close()

    def _handle(self, raw, peer):
        tls = upstream = None
        try:
            raw.settimeout(4)
            tls = self.context.wrap_socket(raw, server_side=True, do_handshake_on_connect=False)
            with self.lock:
                self.connections.discard(raw)
                if not self._alive():
                    return
                self.connections.add(tls)
            tls.do_handshake()
            reply = self._auth(read_line(tls), peer)
            if reply is None:
                return
            if reply != b"OK\n":
                tls.sendall(reply)
                return
            # Open only this fixed local wizard after authenticating the request.
            upstream = socket.create_connection(self.target, timeout=4)
            with self.lock:
                if not self._alive():
                    return
                self.connections.add(upstream)
            tls.sendall(reply)
            tls.settimeout(4)
            upstream.settimeout(4)
            while self._alive():
                readable, _, _ = select.select([tls, upstream], [], [], .25)
                if tls.pending() and tls not in readable:
                    readable.append(tls)
                for source in readable:
                    chunk = source.recv(16384)
                    if not chunk:
                        return
                    (upstream if source is tls else tls).sendall(chunk)
        except (OSError, ValueError):
            # Never log client data, capability secrets or internal web traffic.
            pass
        finally:
            with self.lock:
                for s in (raw, tls, upstream):
                    if s is not None:
                        self.connections.discard(s)
                        try:
                            s.close()
                        except OSError:
                            pass
            self.slots.release()

    def close(self):
        with self.lock:
            if self.closed.is_set():
                return
            self.closed.set()
            self.claim = self.session = self.code = None
            self.listener.close()
            for s in list(self.connections):
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                try:
                    s.close()
                except OSError:
                    pass
            self.connections.clear()


def start_lan(web_token):
    """Called only after the owner approves fixed local preparation."""
    address = select_lan()
    context, pin = ephemeral_tls()
    return PairingBridge(address, context, pin, web_token)
