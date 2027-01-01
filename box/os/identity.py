"""Bip OS enrollment and ownership-claim development core.

Does not install packages, run a service, open network listeners, configure
the operating system, or authorize the Bip Home wizard. The image builder
will eventually consume only the per-device folder, never the label folder.
"""
import argparse
import fcntl
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import ssl
import stat
import subprocess
import tempfile
import time
from contextlib import contextmanager

HEX32 = re.compile(r"[0-9a-f]{32}")
HEX64 = re.compile(r"[0-9a-f]{64}")
LABEL = re.compile(r"bipbox:v1:([0-9a-f]{32}):([0-9a-f]{64}):([0-9a-f]{64})")
CLAIM_WINDOW = 600


def digest(value):
    return hashlib.sha256(bytes.fromhex(value)).hexdigest()


def pin_for(cert):
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(Path(cert).read_text())).hexdigest()


def private_write(path, text):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        out.write(text)
        out.flush()
        os.fsync(out.fileno())


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def enroll(out, *, render_qr=False):
    """Explicit offline manufacturing operation into a NEW directory only."""
    out = Path(out)
    out.mkdir(mode=0o700)  # no overwrite, no recursive or existing path acceptance
    device = out / "device"
    label = out / "private-owner-label"
    device.mkdir(mode=0o700)
    label.mkdir(mode=0o700)
    identity = secrets.token_hex(16)
    claim = secrets.token_hex(32)
    cert, key = device / "cert.pem", device / "key.pem"
    # Enrolling one identity per physical unit is mandatory. Never clone the
    # personalized directory. The initial certificate lifetime is a pilot choice.
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "ec",
                    "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                    "-days", "730", "-subj", "/CN=Bip Box " + identity,
                    "-keyout", str(key), "-out", str(cert)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=20,
                   umask=0o077)
    cert.chmod(0o600)
    key.chmod(0o600)
    pin = pin_for(cert)
    state = {"version": 1, "device_id": identity, "pin": pin,
             "claim_hash": digest(claim), "owner_hash": None}
    private_write(device / "state.json", json.dumps(state, separators=(",", ":")) + "\n")
    code = f"bipbox:v1:{identity}:{pin}:{claim}"
    private_write(label / "ownership-code.txt", code + "\n")
    if render_qr:
        # The secret is passed on stdin, never in process arguments or logs.
        png = subprocess.run(["/usr/bin/qrencode", "-t", "PNG", "-s", "5", "-o", "-"],
                             input=code.encode("ascii"), stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, check=True, timeout=10).stdout
        if not png.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError("QR renderer did not return a PNG")
        fd = os.open(label / "ownership-qr.png", os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "wb") as target:
            target.write(png)
            target.flush()
            os.fsync(target.fileno())
    sync_dir(device)
    sync_dir(label)
    sync_dir(out)
    # No ownership secret or private key is sent to stdout.
    return identity


def parse_label(code):
    if not isinstance(code, str) or len(code) > 180:
        raise ValueError("Invalid owner label")
    match = LABEL.fullmatch(code.strip())
    if not match:
        raise ValueError("Invalid owner label")
    return match.groups()


def valid_hex(value, pattern=HEX64):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


class Ownership:
    """Persistent atomic state, local claim window and no implicit reset.

    A phone must generate and safely persist an independent owner secret
    before transmitting the claim. If a reply is lost, the same secret can
    authenticate via owner status after restart; the printed claim no longer
    works. This prototype DOES NOT grant system or wizard access.
    """
    def __init__(self, directory, *, clock=time.monotonic, claim_seconds=CLAIM_WINDOW):
        self.directory = Path(directory)
        if self.directory.is_symlink() or stat.S_IMODE(self.directory.stat().st_mode) & 0o077:
            raise ValueError("Device directory must be private")
        self.clock = clock
        self.deadline = clock() + claim_seconds
        with self._locked():
            state = self._read()
            if not hmac.compare_digest(state["pin"], pin_for(self.directory / "cert.pem")):
                raise ValueError("Device certificate mismatch")

    @contextmanager
    def _locked(self):
        fd = os.open(self.directory / ".lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield
        finally:
            os.close(fd)

    def _read(self):
        fd = os.open(self.directory / "state.json", os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "r", encoding="utf-8") as inp:
            state = json.loads(inp.read(4096))
        if not isinstance(state, dict) or set(state) != {"version", "device_id", "pin", "claim_hash", "owner_hash"}:
            raise ValueError("Invalid ownership state")
        if type(state["version"]) is not int or state["version"] != 1 or not valid_hex(state["device_id"], HEX32) or not valid_hex(state["pin"]):
            raise ValueError("Invalid ownership state")
        fresh = valid_hex(state["claim_hash"]) and state["owner_hash"] is None
        claimed = state["claim_hash"] is None and valid_hex(state["owner_hash"])
        if not (fresh or claimed):
            raise ValueError("Invalid ownership state")
        return state

    def _commit(self, state):
        # The same-directory replace is atomic. fsync before reporting success.
        fd, name = tempfile.mkstemp(prefix=".state-", dir=self.directory)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as out:
                json.dump(state, out, separators=(",", ":"))
                out.write("\n")
                out.flush()
                os.fsync(out.fileno())
            os.replace(name, self.directory / "state.json")
            sync_dir(self.directory)
        finally:
            if os.path.exists(name):
                os.unlink(name)

    def metadata(self):
        """Future DNS-SD TXT data is a hint, never a trust anchor."""
        with self._locked():
            state = self._read()
            if state["owner_hash"] is not None or self.clock() >= self.deadline:
                return None  # stop unclaimed-device advertisement
            return {"v": "1", "id": state["device_id"], "service": "_bip-box._tcp"}

    def claim(self, device_id, claim, owner):
        if not valid_hex(device_id, HEX32) or not valid_hex(claim) or not valid_hex(owner):
            return False
        # Reusing the printed code as ongoing owner credential would disclose it.
        if hmac.compare_digest(claim, owner):
            return False
        with self._locked():
            state = self._read()
            if self.clock() >= self.deadline or state["owner_hash"] is not None:
                return False
            if not hmac.compare_digest(device_id, state["device_id"]) or not hmac.compare_digest(digest(claim), state["claim_hash"]):
                return False
            state["claim_hash"] = None
            state["owner_hash"] = digest(owner)
            self._commit(state)
            return True

    def owner_status(self, device_id, owner):
        if not valid_hex(device_id, HEX32) or not valid_hex(owner):
            return False
        with self._locked():
            state = self._read()
            return state["owner_hash"] is not None and hmac.compare_digest(device_id, state["device_id"]) and hmac.compare_digest(digest(owner), state["owner_hash"])

    def tls_context(self):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(self.directory / "cert.pem", self.directory / "key.pem")
        return ctx

    def request(self, message):
        """One strict request over an already authenticated/pinned TLS transport.

        No terminal, file paths, shell actions, web token, or admin capability.
        A production transport must also implement local-interface restriction,
        bounded connection/rate limits and physical/lifecycle authorization.
        """
        if not isinstance(message, dict):
            return {"ok": False}
        if set(message) == {"op", "device", "claim", "owner"} and message["op"] == "CLAIM":
            good = self.claim(message["device"], message["claim"], message["owner"])
        elif set(message) == {"op", "device", "owner"} and message["op"] == "STATUS":
            good = self.owner_status(message["device"], message["owner"])
        else:
            good = False
        return {"ok": True, "state": "claimed"} if good else {"ok": False}


def main():
    parser = argparse.ArgumentParser(description="Offline Bip OS per-device enrollment pilot. Never installs or starts services.")
    parser.add_argument("output", type=Path, help="A NEW private output directory")
    parser.add_argument("--qr", action="store_true", help="Render a private PNG label using locally installed qrencode")
    args = parser.parse_args()
    try:
        enroll(args.output, render_qr=args.qr)
    except (OSError, ValueError, subprocess.SubprocessError):
        parser.exit(1, "Enrollment failed. Do not use an incomplete output directory. No services were started.\n")
    print("Enrollment generated. Transfer only device/ to the intended unit; keep private-owner-label/ private.")
    print("Development fixture only — do not deploy or distribute as a finished OS.")


if __name__ == "__main__":
    main()
