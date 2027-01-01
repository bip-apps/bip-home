import ipaddress
import json
import hashlib
import secrets
import socket
import ssl
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

from identity import enroll, Ownership, parse_label
from claim_service import ClaimListener, Budget, discovery_record, lan_address, parse_request


class ClaimTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        out = Path(self.tmp.name) / "unit"
        enroll(out)
        self.device = out / "device"
        self.id, self.pin, self.code = parse_label((out / "private-owner-label/ownership-code.txt").read_text())
        self.owner = secrets.token_hex(32)
        self.box = Ownership(self.device)
        self.events = []
        outer = self
        class Publisher:
            def __init__(self, meta, addr, port):
                outer.events.append(("publish", discovery_record(meta, addr, port)))
            def close(self):
                outer.events.append(("close", None))
        self.stop = threading.Event()
        self.server = ClaimListener(self.box, ipaddress.IPv4Interface("127.0.0.1/24"),
                                    publisher=Publisher, stop=self.stop, seconds=15)
        self.thread = threading.Thread(target=self.server.run)
        self.thread.start()
        self.addCleanup(self.shutdown)

    def shutdown(self):
        self.stop.set()
        self.thread.join(10)
        self.assertFalse(self.thread.is_alive())

    def request(self, message, pin=None, raw=False):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        with socket.create_connection(self.server.address, timeout=3) as sock:
            with ctx.wrap_socket(sock, server_hostname="fixture") as tls:
                if hashlib.sha256(tls.getpeercert(binary_form=True)).hexdigest() != (pin or self.pin):
                    return None
                tls.sendall(message if raw else (json.dumps(message)+"\n").encode())
                return json.loads(tls.makefile("rb").readline(128))

    def claim(self):
        return dict(op="CLAIM", device=self.id, claim=self.code, owner=self.owner)

    def test_pin_claim_status_replay_and_advertisement(self):
        self.assertIsNone(self.request(self.claim(), "0"*64))
        self.assertFalse(self.box.owner_status(self.id,self.owner))
        self.assertEqual(self.request(self.claim()), {"ok": True, "state": "claimed"})
        self.assertEqual(self.request(self.claim()), {"ok":False})
        self.assertEqual(self.request(dict(op="STATUS",device=self.id,owner=self.owner)), {"ok":True,"state":"claimed"})
        self.assertEqual(self.request(dict(op="STATUS",device=self.id,owner="0"*64)), {"ok":False})
        deadline = time.monotonic() + 2
        while len(self.events) < 2 and time.monotonic() < deadline:
            time.sleep(.03)
        self.assertEqual([e[0] for e in self.events], ["publish", "close"])
        props = self.events[0][1]["properties"]
        self.assertEqual(props, {"id":self.id,"v":"1"})
        self.assertTrue(Ownership(self.device).owner_status(self.id,self.owner))

    def test_strict_network_protocol(self):
        for value in [b'{"op":"CLAIM","op":"STATUS"}\n', b'{"op":1}\n',
                      b'x'*513+b'\n', b'{"op":"INSTALL"}\n', b'{}\n{}\n']:
            self.assertEqual(self.request(value, raw=True), {"ok":False})
        self.assertFalse(self.box.owner_status(self.id,self.owner))

    def test_peer_boundary(self):
        self.assertTrue(self.server.peer_ok("127.0.0.2"))
        self.assertFalse(self.server.peer_ok("127.1.0.1"))
        self.assertFalse(self.server.peer_ok("127.0.0.255"))


class PolicyTests(unittest.TestCase):
    def test_budget(self):
        t = [0]
        budget = Budget(lambda:t[0])
        self.assertTrue(all(budget.take() for _ in range(12)))
        self.assertFalse(budget.take())
        t[0] += 1
        self.assertTrue(budget.take())
        self.assertFalse(budget.take())

    def test_bind_address(self):
        def adapter(ip, prefix):
            return json.dumps([dict(ifname="eth0",flags=["UP"],addr_info=[dict(family="inet",scope="global",local=ip,prefixlen=prefix)])]).encode()
        with patch("claim_service.subprocess.check_output",return_value=adapter("192.168.1.5",24)):
            self.assertEqual(str(lan_address("eth0")),"192.168.1.5/24")
            with self.assertRaises(ValueError): lan_address("eth0","192.168.1.6")
        for ip, prefix in [("8.8.8.8",24),("100.64.0.1",24),("10.1.2.3",8),("10.1.2.3",32)]:
            with patch("claim_service.subprocess.check_output",return_value=adapter(ip,prefix)):
                with self.assertRaises(ValueError): lan_address("eth0")

    def test_source_duplicate_rejected(self):
        with self.assertRaises(ValueError): parse_request(b'{"op":"STATUS","op":"CLAIM"}')


if __name__ == "__main__":
    unittest.main(verbosity=2)
