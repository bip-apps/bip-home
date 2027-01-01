"""Only loopback test fixtures; never accesses the installed wizard."""
import hashlib
import http.server
import ipaddress
import socket
import ssl
import threading
import time
import unittest
from unittest.mock import patch
from lan_pairing import PairingBridge, ephemeral_tls, read_line, select_lan


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.requests.append(self.path)
        self.send_response(200)
        self.send_header("Content-Length", "7")
        self.end_headers()
        self.wfile.write(b"fixture")
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.requests.append(body)
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *_):
        pass


class TestBridge(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.context, cls.pin = ephemeral_tls()

    def setUp(self):
        self.target = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.target.requests = []
        threading.Thread(target=self.target.serve_forever, daemon=True).start()
        self.addCleanup(self.target.server_close)
        self.addCleanup(self.target.shutdown)
        self.bridge = self.new_bridge()
        self.code = self.bridge.code.split(":")[-2]

    def new_bridge(self, **kwargs):
        bridge = PairingBridge(ipaddress.IPv4Interface("127.0.0.1/8"), self.context,
                               self.pin, "a" * 48, target=self.target.server_address,
                               **kwargs)
        self.addCleanup(bridge.close)
        return bridge

    def connect(self, pin=None, bridge=None):
        # Certificate verification is done explicitly *before* sending secrets.
        # This fixture uses a self-signed ephemeral certificate, not system trust.
        bridge = bridge or self.bridge
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        raw = socket.create_connection(("127.0.0.1", bridge.port), timeout=2)
        tls = ctx.wrap_socket(raw, server_hostname="localhost")
        if hashlib.sha256(tls.getpeercert(binary_form=True)).hexdigest() != (pin or self.pin):
            tls.close()
            raise ValueError("Wrong certificate pin")
        self.addCleanup(tls.close)
        return tls

    def request(self, line):
        tls = self.connect()
        tls.sendall(line + b"\n")
        return tls

    def claim(self):
        s = self.request(b"CLAIM " + self.code.encode())
        reply = read_line(s)
        self.assertRegex(reply, rb"^OK [0-9a-f]{64}$")
        s.close()
        return reply[3:]

    def test_pin_mismatch_does_not_claim(self):
        with self.assertRaises(ValueError):
            self.connect("0" * 64)
        self.assertEqual(self.bridge.status(), "waiting")
        self.assertEqual(self.target.requests, [])

    def test_auth_and_replay(self):
        with self.request(b"OPEN " + b"f" * 64) as s:
            self.assertEqual(s.recv(1), b"")
        with self.request(b"CLAIM " + b"f" * 64) as s:
            self.assertEqual(s.recv(1), b"")
        self.assertEqual(self.target.requests, [])
        session = self.claim()
        self.assertIsNone(self.bridge.code)
        self.assertEqual(self.bridge.status(), "connected")
        with self.request(b"CLAIM " + self.code.encode()) as s:
            self.assertEqual(s.recv(1), b"")
        with self.request(b"OPEN " + b"f" * 64) as s:
            self.assertEqual(s.recv(1), b"")
        self.assertEqual(self.target.requests, [])
        with self.request(b"OPEN " + session) as s:
            self.assertEqual(read_line(s), b"OK")
            s.sendall(b"GET /setup HTTP/1.0\r\nHost: 127.0.0.1:8090\r\n\r\n")
            data = b""
            while True:
                part = s.recv(4096)
                if not part:
                    break
                data += part
            self.assertTrue(data.endswith(b"fixture"))
        with self.request(b"OPEN " + session) as s:
            self.assertEqual(read_line(s), b"OK")
            s.sendall(b"POST /setup HTTP/1.0\r\nHost: 127.0.0.1:8090\r\nContent-Length: 5\r\n\r\nhello")
            data = b""
            while True:
                part = s.recv(4096)
                if not part:
                    break
                data += part
            self.assertTrue(data.endswith(b"hello"))
        self.assertEqual(self.target.requests, ["/setup", b"hello"])

    def test_expired_claim(self):
        bridge = self.new_bridge(claim_seconds=.1)
        time.sleep(.4)
        self.assertEqual(bridge.status(), "closed")
        with self.assertRaises(OSError):
            self.connect(bridge=bridge)

    def test_close_revokes_connections(self):
        session = self.claim()
        with self.request(b"OPEN " + session) as s:
            self.assertEqual(read_line(s), b"OK")
            self.bridge.close()
            self.assertEqual(s.recv(1), b"")
        self.assertEqual(self.bridge.status(), "closed")

    def test_session_expiry_after_claim(self):
        bridge = self.new_bridge(session_seconds=.15)
        with self.connect(bridge=bridge) as s:
            s.sendall(b"CLAIM "+bridge.claim.encode()+b"\n")
            self.assertRegex(read_line(s), rb"^OK ")
        time.sleep(.5)
        self.assertEqual(bridge.status(), "closed")


class TestSelection(unittest.TestCase):
    def test_private_default(self):
        with patch("lan_pairing.subprocess.check_output", side_effect=[
            b'[{"dev":"eth0"}]',
            b'[{"addr_info":[{"family":"inet","scope":"global","local":"192.168.1.10","prefixlen":24}]}]'
        ]):
            self.assertEqual(str(select_lan()), "192.168.1.10/24")

    def test_ambiguous_default(self):
        with patch("lan_pairing.subprocess.check_output", return_value=b'[{"dev":"eth0"},{"dev":"wlan0"}]'):
            with self.assertRaises(ValueError):
                select_lan()

    def test_public_or_overlay_refused(self):
        for ip in ("8.8.8.8", "100.72.1.2"):
            with patch("lan_pairing.subprocess.check_output", side_effect=[
                b'[{"dev":"eth0"}]',
                ('[{"addr_info":[{"family":"inet","scope":"global","local":"%s","prefixlen":24}]}]' % ip).encode()
            ]):
                with self.assertRaises(ValueError):
                    select_lan()


if __name__ == "__main__":
    unittest.main()
