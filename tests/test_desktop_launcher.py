import importlib.util
import pathlib
import tempfile
import unittest
from unittest.mock import patch

path = pathlib.Path(__file__).resolve().parents[1] / "desktop" / "launcher.py"
spec = importlib.util.spec_from_file_location("desktop_launcher", path)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class DesktopTest(unittest.TestCase):
    def test_fresh_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)/"home"
            self.assertEqual(m.classify(p),"fresh")
            p.mkdir()
            self.assertEqual(m.classify(p),"existing")
            (p/".phone-prepared").touch()
            self.assertEqual(m.classify(p),"resume")
            (p/".setup-done").touch()
            self.assertEqual(m.classify(p),"complete")

    def test_symlink_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)/"home"
            p.symlink_to("missing")
            self.assertEqual(m.classify(p),"existing")

    def test_plan(self):
        f=dict(state="fresh",compatible=True,docker=False,ssh=False)
        self.assertEqual(m.action_plan(f,"desktop"),"dependencies")
        self.assertIsNone(m.action_plan(f,"lan"))
        f["lan"]=True
        self.assertEqual(m.action_plan(f,"lan"),"dependencies")
        f["docker"]=True
        self.assertEqual(m.action_plan(f,"lan"),"desktop")
        self.assertEqual(m.action_plan(f,"desktop"),"desktop")
        self.assertIsNone(m.action_plan(f,"phone"))
        f["ssh"]=True
        self.assertEqual(m.action_plan(f,"phone"),"phone")
        f["state"]="resume"
        self.assertEqual(m.action_plan(f,"phone"),"resume-phone")
        self.assertEqual(m.action_plan(f,"desktop"),"resume-desktop")
        self.assertEqual(m.action_plan(f,"lan"),"resume-desktop")
        for state in ("complete","existing"):
            f["state"]=state
            self.assertIsNone(m.action_plan(f,"desktop"))
        f["state"]="fresh";f["compatible"]=False
        self.assertIsNone(m.action_plan(f,"desktop"))
        self.assertIsNone(m.action_plan(f,"evil"))

    def test_strict_output(self):
        token="a"*48
        url="http://127.0.0.1:8090/setup?token="+token
        self.assertEqual(m.parse_output("BIP_DESKTOP_URL="+url),("url",url))
        self.assertEqual(m.parse_output("BIP_DEPS_READY"),("deps",""))
        code="biphome-web:v1:192.168.1.5:22:SHA256:"+"A"*43+":"+token
        self.assertEqual(m.parse_output(code),("phone",code))
        for line in ("BIP_DESKTOP_URL=http://example.org/setup?token="+token,
                     "BIP_DESKTOP_URL="+url+"#xyz","Error: token="+token,"echo "+code):
            self.assertEqual(m.parse_output(line),(None,None))
        self.assertEqual(m.parse_output("Error: port occupied"),("error","Error: port occupied"))

    def test_invalid_action_never_spawns(self):
        import queue
        q=queue.Queue()
        with patch.object(m.subprocess,"Popen") as spawn:
            m.run_action("arbitrary shell",q)
            spawn.assert_not_called()
        self.assertNotEqual(q.get_nowait()[1],0)

if __name__ == "__main__":
    unittest.main()
