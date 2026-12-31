#!/usr/bin/python3
"""Terminal-only owner-authorized setup, using the desktop pilot's LAN bridge."""
import argparse
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/bip-home-setup")
                if Path(__file__).name == "bip-home-headless" else str(Path(__file__).resolve().parent))
from setup_common import HELPER, action_plan, facts, parse_output
from lan_pairing import start_lan

ALLOWED = {"dependencies": "deps", "desktop": "url", "resume-desktop": "url"}


def prepare(action):
    """The OS alone prompts for sudo. Capture, never echo privileged output."""
    if action not in ALLOWED:
        raise ValueError("Unsupported action")
    found = []
    with subprocess.Popen(["/usr/bin/sudo", "--", HELPER, action],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf-8", errors="replace") as proc:
        for line in proc.stdout:
            kind, value = parse_output(line)
            if kind == ALLOWED[action]:
                found.append(value)
                if len(found) > 1:
                    # Ambiguous protocol output must never authorize a connection.
                    found = found[:2]
        if proc.wait() or len(found) != 1:
            raise RuntimeError("Preparation did not return one successful result")
    return found[0]


def describe(f):
    print("Bip Home — screenless Linux setup")
    print("Computer state:", {"fresh": "Ready for a new setup", "resume": "Incomplete setup — can resume",
          "complete": "Already installed — use the existing server",
          "existing": "Existing directory — will not overwrite"}.get(f["state"], "Unknown"))
    print("Resources:", "Compatible" if f["compatible"] else "Below minimum (64-bit Linux, 4 GiB RAM, 40 GiB free)")
    print("Docker:", "Found" if f["docker"] else "Not installed")
    print("Private home network:", "Available" if f["lan"] else "No single private IPv4 network found")


def confirm():
    return input("Continue? Type yes to authorize preparation: ").strip().lower() == "yes"


def show_code(code):
    # QR credentials are never passed on command lines or written to a file.
    print("On the same home Wi-Fi, use the matching development BipPlay/BipPic.")
    print("Choose Set up a new Bip Home; scan the QR from another screen or paste the private code.")
    print("This code works once, expires in 10 minutes, and must not be shared.")
    try:
        if shutil.get_terminal_size().columns >= 70:
            subprocess.run(["/usr/bin/qrencode", "-t", "ANSIUTF8", "-o", "-"],
                           input=code.encode("ascii"), check=True, timeout=10,
                           stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        # Plain-code paste is available even when no terminal QR can be rendered.
        pass
    print(code, flush=True)


def serve(token):
    bridge = start_lan(token)
    try:
        code = bridge.code
        if not code:
            raise RuntimeError("No setup code")
        show_code(code)
        del code
        print("Keep this terminal open. Press Ctrl+C only when setup has finished on your phone.")
        connected = False
        while True:
            state = bridge.status()
            if state == "closed":
                print("Private connection expired. If setup is incomplete, run bip-home-headless again.")
                return 2
            if state == "connected" and not connected:
                connected = True
                print("Phone verified and connected. Finish setup on your phone.", flush=True)
            time.sleep(.5)
    finally:
        bridge.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Prepare Bip Home from a trusted Linux terminal, no monitor needed.")
    parser.add_argument("--check", action="store_true", help="Read-only compatibility report; no pairing or sudo")
    args = parser.parse_args(argv)
    if not args.check and (not sys.stdin.isatty() or not sys.stdout.isatty()):
        print("Use an interactive private terminal, not a pipe or unattended job.", file=sys.stderr)
        return 2
    if not args.check and os.geteuid() == 0:
        print("Run as your normal administrator user, not as root. The setup connection must be unprivileged.", file=sys.stderr)
        return 2
    try:
        f = facts()
        describe(f)
        if args.check:
            return 0
        action = action_plan(f, "lan")
        if action not in ALLOWED:
            print("Preparation unavailable. Existing installations will not be overwritten. A private LAN is required.")
            return 2
        print("Only the fixed Bip Home helper will receive administrator approval.")
        print("The existing SSH service (if used to access this terminal) is not reconfigured.")
        if not confirm():
            print("Cancelled. Nothing prepared.")
            return 2
        if action == "dependencies":
            print("Preparing Docker dependencies through the operating system. Wait for completion.", flush=True)
            prepare("dependencies")
            f = facts()
            action = action_plan(f, "lan")
            if action != "desktop":
                print("Dependency preparation did not produce a compatible fresh setup. No wizard started.")
                return 2
            print("Docker is ready. Approve the separate setup step.")
            if not confirm():
                return 2
        print("Preparing the private local wizard. Administrator approval may be requested.", flush=True)
        url = prepare(action)
        # prepare accepted only the exact loopback URL/tag from the shared parser.
        token = url.rsplit("token=", 1)[1]
        return serve(token)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, EOFError, StopIteration):
        # No exception details or private helper output are emitted.
        print("Setup could not continue. Check the private network, sudo permission and compatibility; retry if incomplete.", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nSetup connection closed. Check the installation result on your phone.")
        return 130


if __name__ == "__main__":
    # HUP/TERM also unwind the bridge when an SSH terminal is lost.
    def stopped(_signum, _frame):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, stopped)
    signal.signal(signal.SIGHUP, stopped)
    sys.exit(main())
