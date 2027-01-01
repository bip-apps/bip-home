import concurrent.futures
import ipaddress
from pathlib import Path
import secrets
import tempfile
import unittest
from unittest.mock import patch

from first_boot import Activation, start, wait_for_lan
from identity import Ownership, enroll, parse_label


class FirstBootTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.state=Path(self.tmp.name)/"unit"
        enroll(self.state)
        self.device=self.state/"device"
        self.code=parse_label((self.state/"private-owner-label/ownership-code.txt").read_text())
        self.lifecycle=Activation(self.state)
        self.box=Ownership(self.device)

    def test_no_arm_no_network(self):
        def fail(_): self.fail("must not probe LAN without arm")
        with self.assertRaises(FileNotFoundError): start(self.state,wait=fail)

    def test_consumed_once_across_restart(self):
        self.lifecycle.arm(self.box)
        nonce=self.lifecycle.check(self.box)
        self.lifecycle.consume(self.box,nonce)
        self.assertFalse((self.state/"arm.json").exists())
        self.assertTrue((self.state/("spent-"+nonce+".json")).is_file())
        with self.assertRaises(FileNotFoundError): Activation(self.state).check(Ownership(self.device))

    def test_not_rearmed_by_claim(self):
        self.lifecycle.arm(self.box)
        nonce=self.lifecycle.check(self.box)
        self.lifecycle.consume(self.box,nonce)
        ident,_,claim=self.code
        self.assertTrue(self.box.claim(ident,claim,secrets.token_hex(32)))
        with self.assertRaises(ValueError): self.lifecycle.arm(Ownership(self.device))

    def test_no_lan_preserves_token(self):
        self.lifecycle.arm(self.box)
        def fail(_): raise TimeoutError()
        with self.assertRaises(TimeoutError): start(self.state,wait=fail)
        self.assertTrue((self.state/"arm.json").exists())

    def test_spent_before_listener_run(self):
        self.lifecycle.arm(self.box)
        state=self.state
        events=[]
        class Listener:
            def __init__(self,box,lan,port):
                events.append("bound")
                self.listener=self
                self.assertion=(state/"arm.json").exists()
            def run(self):
                if not self.assertion or (state/"arm.json").exists():
                    raise AssertionError("arm must be spent before listener runs")
                events.append("ran")
            def close(self): events.append("closed")
        start(state,listener=Listener,wait=lambda _:ipaddress.IPv4Interface("192.168.50.2/24"))
        self.assertEqual(events,["bound","ran"])

    def test_concurrent_consumption(self):
        self.lifecycle.arm(self.box)
        nonce=self.lifecycle.check(self.box)
        def claim(_):
            try:
                Activation(self.state).consume(Ownership(self.device),nonce)
                return True
            except (OSError,ValueError): return False
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            self.assertEqual(list(pool.map(claim,range(6))).count(True),1)

    def test_mismatched_marker_refused(self):
        self.lifecycle.arm(self.box)
        p=self.state/"arm.json"
        text=p.read_text().replace(self.code[0],"0"*32)
        p.write_text(text)
        with self.assertRaises(ValueError): self.lifecycle.check(self.box)


if __name__=="__main__": unittest.main(verbosity=2)
