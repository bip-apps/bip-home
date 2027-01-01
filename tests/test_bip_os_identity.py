import concurrent.futures
import json
import os
from pathlib import Path
import secrets
import socket
import ssl
import tempfile
import threading
import unittest
from unittest.mock import patch
import subprocess
from identity import Ownership, enroll, parse_label, pin_for

def new_secret():
    return secrets.token_hex(32)


class TestIdentity(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.out = Path(self.tmp.name)/"unit"
        enroll(self.out)
        self.device = self.out/"device"
        self.label = self.out/"private-owner-label"/"ownership-code.txt"
        self.ident, self.pin, self.claim = parse_label(self.label.read_text())
        self.owner = new_secret()
        self.box = Ownership(self.device)

    def test_enrollment_private_unique(self):
        self.assertEqual(self.pin, pin_for(self.device/"cert.pem"))
        self.assertEqual(self.device.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.label.stat().st_mode & 0o777, 0o600)
        self.assertNotIn(self.claim, (self.device/"state.json").read_text())
        other = Path(self.tmp.name)/"second"
        enroll(other)
        i,p,c = parse_label((other/"private-owner-label"/"ownership-code.txt").read_text())
        self.assertNotEqual((i,p,c),(self.ident,self.pin,self.claim))
        self.assertNotEqual(i,self.ident); self.assertNotEqual(p,self.pin); self.assertNotEqual(c,self.claim)
        with self.assertRaises(FileExistsError):
            enroll(self.out)

    def test_label_parser_and_private_qr_file(self):
        for code in ("bipbox:v2:"+self.ident+":"+self.pin+":"+self.claim,
                     "bipbox:v1:"+self.ident+":"+self.pin+":"+self.claim+":extra",
                     "x"*181):
            with self.assertRaises(ValueError):
                parse_label(code)
        out = Path(self.tmp.name)/"qr-unit"
        run_original = subprocess.run
        qr_calls = []
        def fake_qr(cmd, **kwargs):
            if cmd[0] == "/usr/bin/qrencode":
                qr_calls.append((cmd, kwargs))
                return subprocess.CompletedProcess(cmd,0,stdout=b"\x89PNG\r\n\x1a\nfixture")
            return run_original(cmd, **kwargs)
        with patch("identity.subprocess.run",side_effect=fake_qr):
            enroll(out,render_qr=True)
        code = (out/"private-owner-label"/"ownership-code.txt").read_text().strip()
        self.assertEqual(qr_calls[0][1]["input"],code.encode("ascii"))
        self.assertNotIn(code, qr_calls[0][0])
        self.assertEqual((out/"private-owner-label"/"ownership-qr.png").stat().st_mode & 0o777,0o600)

    def test_metadata_untrusted_and_sparse(self):
        self.assertEqual(self.box.metadata(), {"v":"1", "id":self.ident, "service":"_bip-box._tcp"})
        self.assertNotIn(self.pin, json.dumps(self.box.metadata()))
        self.assertNotIn(self.claim, json.dumps(self.box.metadata()))

    def test_wrong_id_and_secret_and_reuse(self):
        self.assertFalse(self.box.claim("0"*32,self.claim,self.owner))
        self.assertFalse(self.box.claim(self.ident,new_secret(),self.owner))
        self.assertFalse(self.box.claim(self.ident,self.claim,self.claim))
        self.assertFalse(self.box.claim(self.ident,self.claim,"short"))
        self.assertTrue(self.box.claim(self.ident,self.claim,self.owner))
        self.assertFalse(self.box.claim(self.ident,self.claim,new_secret()))
        self.assertIsNone(self.box.metadata())
        saved = (self.device/"state.json").read_text()
        self.assertNotIn(self.claim,saved); self.assertNotIn(self.owner,saved)
        self.assertIsNone(json.loads(saved)["claim_hash"])

    def test_lost_reply_recovery_and_restart(self):
        self.assertTrue(self.box.claim(self.ident,self.claim,self.owner))
        restarted = Ownership(self.device)
        self.assertTrue(restarted.owner_status(self.ident,self.owner))
        self.assertFalse(restarted.owner_status(self.ident,new_secret()))
        self.assertFalse(restarted.owner_status(self.ident,self.claim))
        self.assertFalse(restarted.claim(self.ident,self.claim,new_secret()))
        self.assertIsNone(restarted.metadata())

    def test_expiry(self):
        now = [1.]
        box = Ownership(self.device, clock=lambda: now[0], claim_seconds=10)
        self.assertIsNotNone(box.metadata())
        now[0] = 11.
        self.assertIsNone(box.metadata())
        self.assertFalse(box.claim(self.ident,self.claim,self.owner))

    def test_single_concurrent_winner(self):
        owners = [new_secret() for _ in range(12)]
        with concurrent.futures.ThreadPoolExecutor(max_workers=12) as executor:
            results = list(executor.map(lambda owner: Ownership(self.device).claim(self.ident,self.claim,owner), owners))
        self.assertEqual(results.count(True),1)
        for value,owner in zip(results,owners):
            self.assertEqual(self.box.owner_status(self.ident,owner),value)

    def test_invalid_state_fails_closed(self):
        (self.device/"state.json").write_text('{"version":1}')
        with self.assertRaises(ValueError):
            Ownership(self.device)

    def test_strict_protocol(self):
        for entry in [[],{},{"op":"INSTALL"},{"op":"STATUS","device":self.ident,"owner":self.owner,"command":"arbitrary"},
                      {"op":"CLAIM","device":self.ident,"claim":self.claim,"owner":self.owner,"path":"/"}]:
            self.assertEqual(self.box.request(entry),{"ok":False})
        self.assertFalse(self.box.owner_status(self.ident,self.owner))

    def test_tls_round_trip_fixture(self):
        # Loopback only. The client pins before sending any secret. No real
        # device service or production configuration is contacted.
        listener = socket.socket()
        listener.bind(("127.0.0.1",0)); listener.listen(2); listener.settimeout(5)
        self.addCleanup(listener.close)
        requests = []
        errors = []
        def worker():
            try:
                for index in range(2):
                    raw,_ = listener.accept()
                    try:
                        with raw, self.box.tls_context().wrap_socket(raw,server_side=True) as tls:
                            tls.settimeout(3)
                            with tls.makefile("rb") as reader:
                                line = reader.readline(513)
                            if line:
                                requests.append(json.loads(line))
                                tls.sendall((json.dumps(self.box.request(requests[-1]))+"\n").encode())
                    except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                        if index != 0:
                            raise
                        # The first fixture deliberately rejects the pin
                        # and disconnects without transmitting credentials.
            except Exception as e:
                errors.append(e)
        thread = threading.Thread(target=worker, daemon=True); thread.start()
        def connect(pin):
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
            raw = socket.create_connection(listener.getsockname(),timeout=3)
            tls = ctx.wrap_socket(raw,server_hostname="fixture")
            import hashlib,hmac
            if not hmac.compare_digest(hashlib.sha256(tls.getpeercert(binary_form=True)).hexdigest(),pin):
                tls.close(); return None
            return tls
        self.assertIsNone(connect("0"*64))
        with connect(self.pin) as s:
            s.sendall((json.dumps({"op":"CLAIM","device":self.ident,"claim":self.claim,"owner":self.owner})+"\n").encode())
            with s.makefile("rb") as reader:
                reply=json.loads(reader.readline(513))
        thread.join(5)
        self.assertFalse(thread.is_alive()); self.assertEqual(errors,[])
        self.assertEqual(len(requests),1)
        self.assertEqual(reply,{"ok":True,"state":"claimed"})
        self.assertTrue(self.box.owner_status(self.ident,self.owner))


if __name__ == "__main__":
    unittest.main()
