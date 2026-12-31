import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "app"))
from connect_cli import discovery_plan
from server import connect_plan


class DiscoveryPlanTests(unittest.TestCase):
    def test_local_only_advertisement_preview(self):
        plan = connect_plan({
            "done": ["1"], "apps": ["bipplay bippic"],
            "access": ["lan tailscale domain"],
            "address": [
                "bipplay tailscale https://server.tail123.ts.net:8474",
                "bipplay domain https://play.example.org",
                "bipplay lan https://192.168.1.2:7443",
                "bippic lan https://192.168.1.2:7444",
            ],
            "email": ["private@example.org"], "bippic_qr": ["secret"],
        })
        result = discovery_plan(plan)
        self.assertEqual(result["serviceType"], "_bip-home._tcp")
        self.assertEqual(result["port"], 7443)
        self.assertEqual(result["txt"], {"v": "1", "bipplay_port": "7443", "bippic_port": "7444"})
        self.assertFalse(result["publishingEnabled"])
        self.assertTrue(result["requiresPairing"])
        self.assertNotIn("tail123", str(result))
        self.assertNotIn("192.168.1.2", str(result))
        self.assertNotIn("private@example.org", str(result))
        self.assertNotIn("secret", str(result))

    def test_no_advertisement_with_remote_only_or_differing_hosts(self):
        for access, addresses in (
            ("tailscale", ["bipplay tailscale https://home.tail123.ts.net"]),
            ("lan", ["bipplay lan https://10.0.0.2:7443", "bippic lan https://10.0.0.3:7444"]),
        ):
            self.assertFalse(discovery_plan(connect_plan({
                "done": ["1"], "apps": ["bipplay bippic"], "access": [access],
                "address": addresses,
            }))["publishable"])


class PublisherPlanTests(unittest.TestCase):
    def test_only_local_origins_and_safe_display_label(self):
        from connect_publish import service_spec
        plan = connect_plan({
            "done": ["1"], "apps": ["bipplay"], "access": ["lan tailscale"],
            "address": ["bipplay lan https://192.168.1.2:7443",
                        "bipplay tailscale https://home.tail123.ts.net:8474"],
        })
        host, origins, record = service_spec(plan, "Bip Home")
        self.assertEqual(host, "192.168.1.2")
        self.assertEqual(origins, ["https://192.168.1.2:7443"])
        self.assertEqual(record["txt"], {"v": "1", "bipplay_port": "7443"})
        with self.assertRaises(ValueError):
            service_spec(plan, "Bip Home\nsecret")

    def test_no_publish_when_health_fails(self):
        from unittest.mock import patch
        from connect_publish import run
        plan = connect_plan({
            "done": ["1"], "apps": ["bipplay"], "access": ["lan"],
            "address": ["bipplay lan https://192.168.1.2:7443"],
        })
        with patch("connect_publish.healthy", return_value=False):
            with self.assertRaisesRegex(ValueError, "Nothing was announced"):
                run(plan, "Bip Home", "/not-a-real-cert")
