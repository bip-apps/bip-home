"""Actual DNS-SD round trip, only in disposable CI with a loopback fixture."""
import os
import socket
import unittest
from claim_service import Advertisement, SERVICE
from zeroconf import Zeroconf, IPVersion


class TestMdns(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("GITHUB_ACTIONS") == "true", "disposable CI only")
    def test_loopback_discovery(self):
        peer = Zeroconf(interfaces=["127.0.0.1"], ip_version=IPVersion.V4Only)
        self.addCleanup(peer.close)
        ident = "a"*32
        pub = Advertisement({"id":ident,"v":"1"}, "127.0.0.1", 8478)
        self.addCleanup(pub.close)
        info = peer.get_service_info(SERVICE, "Bip Box "+ident+"."+SERVICE, timeout=5000)
        self.assertIsNotNone(info)
        self.assertEqual(info.addresses, [socket.inet_aton("127.0.0.1")])
        self.assertEqual(info.port, 8478)
        self.assertEqual(info.properties, {b"id":ident.encode(),b"v":b"1"})


if __name__ == "__main__":
    unittest.main(verbosity=2)
