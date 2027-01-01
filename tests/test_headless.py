import contextlib
import io
import unittest
from unittest.mock import Mock, patch
import headless as h

T = "a"*48
URL = "http://127.0.0.1:8090/setup?token=" + T


class HeadlessTests(unittest.TestCase):
    def setUp(self):
        self.f = dict(state="fresh", compatible=True, docker=True, ssh=False, lan=True)
        for name, value in [("facts", Mock(return_value=self.f)), ("confirm", Mock(return_value=True)),
                            ("prepare", Mock(return_value=URL)), ("serve", Mock(return_value=0))]:
            p = patch.object(h, name, value); p.start(); self.addCleanup(p.stop)
        for name, value in [("stdin", Mock(isatty=Mock(return_value=True), fileno=Mock(return_value=1))), ("stdout", Mock(isatty=Mock(return_value=True), fileno=Mock(return_value=1)))]:
            p = patch.object(h.sys, name, value); p.start(); self.addCleanup(p.stop)
        p = patch.object(h.os, "geteuid", return_value=1000); p.start(); self.addCleanup(p.stop)

    def test_readonly(self):
        self.assertEqual(h.main(["--check"]), 0)
        h.prepare.assert_not_called(); h.serve.assert_not_called()

    def test_fresh_and_resume(self):
        self.assertEqual(h.main([]), 0)
        h.prepare.assert_called_once_with("desktop")
        h.serve.assert_called_once_with(T)
        self.f["state"] = "resume"
        self.assertEqual(h.main([]), 0)
        self.assertEqual(h.prepare.call_args.args, ("resume-desktop",))

    def test_complete_existing_network_or_resources_rejected(self):
        for f in [dict(state="complete"), dict(state="existing"), dict(lan=False), dict(compatible=False)]:
            old = self.f.copy()
            self.f.update(f)
            self.assertEqual(h.main([]), 2)
            self.f.clear(); self.f.update(old)
        h.prepare.assert_not_called(); h.serve.assert_not_called()

    def test_deps_recheck_and_separate_consent(self):
        h.facts.side_effect = [dict(self.f, docker=False), self.f]
        self.assertEqual(h.main([]), 0)
        self.assertEqual([c.args for c in h.prepare.call_args_list], [("dependencies",), ("desktop",)])
        self.assertEqual(h.confirm.call_count, 2)
        h.serve.assert_called_once_with(T)

    def test_declined_second_approval(self):
        h.facts.side_effect = [dict(self.f, docker=False), self.f]
        h.confirm.side_effect = [True, False]
        self.assertEqual(h.main([]), 2)
        h.prepare.assert_called_once_with("dependencies")
        h.serve.assert_not_called()

    def test_no_tty_or_root(self):
        h.sys.stdin.isatty.return_value = False
        self.assertEqual(h.main([]), 2)
        h.sys.stdin.isatty.return_value = True
        h.os.geteuid.return_value = 0
        self.assertEqual(h.main([]), 2)
        h.prepare.assert_not_called(); h.serve.assert_not_called()

    def test_declined_or_failure(self):
        h.confirm.return_value = False
        self.assertEqual(h.main([]), 2)
        h.prepare.assert_not_called()
        h.confirm.return_value = True; h.prepare.side_effect = RuntimeError("private token")
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            self.assertEqual(h.main([]), 1)
        self.assertNotIn("private token", err.getvalue())
        h.serve.assert_not_called()


class TransportTests(unittest.TestCase):
    def test_fixed_sudo_protocol(self):
        for output, result, allowed in [
            (["BIP_DESKTOP_URL="+URL+"\n"], 0, True),
            (["BIP_DESKTOP_URL="+URL+"\n"]*2, 0, False),
            (["BIP_DESKTOP_URL=http://example.org/setup?token="+T+"\n"], 0, False),
            (["BIP_DESKTOP_URL="+URL+"\n"], 1, False),
            ([], 0, False)
        ]:
            proc=Mock(stdout=iter(output)); proc.wait.return_value=result
            cm=Mock(); cm.__enter__=Mock(return_value=proc); cm.__exit__=Mock(return_value=False)
            with patch.object(h.subprocess,"Popen",return_value=cm) as popen:
                if allowed: self.assertEqual(h.prepare("desktop"), URL)
                else:
                    with self.assertRaises(RuntimeError): h.prepare("desktop")
                self.assertEqual(popen.call_args.args[0],["/usr/bin/sudo","--",h.HELPER,"desktop"])
        with patch.object(h.subprocess,"Popen") as popen:
            with self.assertRaises(ValueError): h.prepare("arbitrary")
            popen.assert_not_called()

    def test_bridge_closed_on_interrupt_or_expiry(self):
        for interrupt in (False, True):
            bridge=Mock(code="fixture-code")
            bridge.status.side_effect = ["waiting", KeyboardInterrupt()] if interrupt else ["waiting","connected","closed"]
            with patch.object(h,"start_lan",return_value=bridge), patch.object(h,"show_code") as show, patch.object(h.time,"sleep"), contextlib.redirect_stdout(io.StringIO()):
                if interrupt:
                    with self.assertRaises(KeyboardInterrupt): h.serve(T)
                else: self.assertEqual(h.serve(T),2)
                show.assert_called_once_with("fixture-code")
                bridge.close.assert_called_once()

    def test_qr_secret_stdin_only(self):
        with patch.object(h.shutil,"get_terminal_size",return_value=Mock(columns=100)), patch.object(h.subprocess,"run") as run, contextlib.redirect_stdout(io.StringIO()):
            h.show_code("fixture-code")
            self.assertNotIn("fixture-code",run.call_args.args[0])
            self.assertEqual(run.call_args.kwargs["input"],b"fixture-code")


if __name__ == "__main__":
    unittest.main()
