#!/usr/bin/python3
"""Bip Home graphical launcher (unprivileged). The privileged helper accepts fixed actions only."""
import base64
import os
import pathlib
import platform
import queue
import re
import shutil
import subprocess
import threading
import webbrowser
import sys
# Installed module is in the package's fixed library directory.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "lib/bip-home-setup") if pathlib.Path(__file__).name == "bip-home-setup"
                else str(pathlib.Path(__file__).resolve().parent))
from lan_pairing import select_lan, start_lan

BASE = pathlib.Path("/opt/bip-home")
HELPER = "/usr/lib/bip-home-setup/prepare"
ACTIONS = frozenset(("dependencies", "desktop", "phone", "resume-desktop", "resume-phone"))
URL = re.compile(r"BIP_DESKTOP_URL=(http://127\.0\.0\.1:8090/setup\?token=[0-9a-f]{48})")
PHONE = re.compile(r"biphome-web:v1:([0-9.]{7,15}):([0-9]{1,5}):SHA256:([A-Za-z0-9+/]{43}):([0-9a-f]{48})")
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")


def classify(base=BASE):
    if (base / ".setup-done").exists():
        return "complete"
    if (base / ".phone-prepared").is_file():
        return "resume"
    if base.exists() or base.is_symlink():
        return "existing"
    return "fresh"


def facts(base=BASE):
    with open("/proc/meminfo") as f:
        memory = int(next(x.split()[1] for x in f if x.startswith("MemTotal:"))) / 1024**2
    disk = shutil.disk_usage("/opt").free / 1024**3
    docker = shutil.which("docker") is not None
    ssh = pathlib.Path("/etc/ssh/ssh_host_ecdsa_key.pub").is_file() and shutil.which("ssh-keygen") is not None
    linux = platform.system() == "Linux" and platform.machine() in ("x86_64", "aarch64", "arm64")
    try:
        select_lan()
        lan = True
    except (OSError, ValueError, subprocess.SubprocessError):
        lan = False
    return {"lan": lan, "state": classify(base), "memory": memory, "disk": disk,
            "docker": docker, "ssh": ssh, "compatible": linux and memory >= 4 and disk >= 40}


def action_plan(f, mode):
    # Existing installation cannot be overwritten, even on healthy hardware.
    if mode == "lan":
        if not f.get("lan"):
            return None
        mode = "desktop"  # Fixed administrator helper, loopback only.
    if mode not in ("desktop", "phone"):
        return None
    if f["state"] == "resume":
        return "resume-" + mode if mode == "desktop" or f["ssh"] else None
    if f["state"] != "fresh" or not f["compatible"]:
        return None
    if not f["docker"]:
        return "dependencies"
    if mode == "phone" and not f["ssh"]:
        return None
    return mode


def parse_output(line):
    """Return only protocol-shaped outputs, never display raw privileged logs."""
    line = ANSI.sub("", line).strip()
    match = URL.fullmatch(line)
    if match:
        return ("url", match.group(1))
    if PHONE.fullmatch(line):
        return ("phone", line)
    if line == "BIP_DEPS_READY":
        return ("deps", "")
    if line.startswith("Error:"):
        # Prevent secret-bearing URLs/QR data from being displayed in generic error text.
        if "token=" not in line and "biphome-web:" not in line:
            return ("error", line[:400])
    return (None, None)


def run_action(action, events):
    if action not in ACTIONS:
        events.put(("finish", 1, None, "Unknown installer action."))
        return
    result = None
    error = "Preparation stopped or administrator approval was cancelled. No success was reported."
    try:
        proc = subprocess.Popen(["/usr/bin/pkexec", "--disable-internal-agent", HELPER, action],
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, encoding="utf-8", errors="replace")
        with proc.stdout:
            for line in proc.stdout:
                kind, data = parse_output(line)
                if kind == "error":
                    error = data
                elif kind:
                    result = (kind, data)
                    # Do not log or echo the private URL or QR.
        rc = proc.wait()
        expected = {"dependencies": "deps", "desktop": "url", "resume-desktop": "url",
                    "phone": "phone", "resume-phone": "phone"}[action]
        if rc == 0 and (result is None or result[0] != expected):
            rc = 1
            error = "Preparation did not return the expected setup result."
        events.put(("finish", rc, result if rc == 0 else None, error))
    except (OSError, ValueError):
        events.put(("finish", 1, None, "Could not start administrator approval. Check your desktop authentication agent."))


def main():
    import tkinter as tk
    from tkinter import ttk, messagebox

    root = tk.Tk()
    root.title("Bip Home Setup")
    root.geometry("760x680")
    root.minsize(660, 620)
    bg, ink, muted, accent = "#f2f6f8", "#18334a", "#526879", "#087c83"
    root.configure(bg=bg)
    style = ttk.Style(root)
    style.theme_use("clam")
    style.configure("TFrame", background=bg)
    style.configure("TLabel", background=bg, foreground=ink, font=("Sans", 11))
    style.configure("Title.TLabel", font=("Sans", 23, "bold"))
    style.configure("Sub.TLabel", foreground=muted, font=("Sans", 11))
    style.configure("TButton", padding=(16, 10), font=("Sans", 11))
    style.configure("Primary.TButton", background=accent, foreground="white", font=("Sans", 11, "bold"))
    style.map("Primary.TButton", background=[("active", "#0a6b71"), ("disabled", "#a8bdc0")])
    style.configure("TRadiobutton", background=bg, foreground=ink, font=("Sans", 11))
    style.configure("Horizontal.TProgressbar", background=accent, troughcolor="#dce8ec")
    body = ttk.Frame(root, padding=(30, 22))
    body.pack(expand=True, fill="both")
    ttk.Label(body, text="Bip Home", style="Title.TLabel").pack(anchor="w")
    ttk.Label(body, text="Your own photos, videos and family circles.", style="Sub.TLabel").pack(anchor="w", pady=(4, 18))
    summary = ttk.Label(body, text="", wraplength=640, justify="left")
    summary.pack(anchor="w", fill="x", pady=(0, 16))
    ttk.Label(body, text="Where do you want to finish setup?", font=("Sans", 12, "bold")).pack(anchor="w")
    mode = tk.StringVar(value="lan")
    local = ttk.Radiobutton(body, text="On this computer — easiest; no SSH required.", value="desktop", variable=mode)
    local.pack(anchor="w", pady=(8, 4))
    lan = ttk.Radiobutton(body, text="On my phone — scan a private QR code on home Wi-Fi.", value="lan", variable=mode)
    lan.pack(anchor="w", pady=(4, 4))
    phone = ttk.Radiobutton(body, text="Advanced — use an existing SSH account.", value="phone", variable=mode)
    phone.pack(anchor="w", pady=(4, 10))
    ttk.Label(body, text="Wi-Fi pairing needs the matching development app, not a password or SSH. Approve setup on this computer.",
              style="Sub.TLabel", wraplength=640).pack(anchor="w", pady=(0, 12))
    status = ttk.Label(body, text="", wraplength=640, justify="left")
    status.pack(anchor="w", fill="x", pady=(4, 8))
    progress = ttk.Progressbar(body, mode="indeterminate")
    progress.pack(fill="x", pady=(0, 10))
    code_frame = ttk.Frame(body)
    code_frame.pack(anchor="center", fill="both", expand=True)
    qr = ttk.Label(code_frame)
    qr.pack(anchor="center")
    qr_text = ttk.Label(code_frame, style="Sub.TLabel", wraplength=640, justify="center")
    qr_text.pack(anchor="center")
    button_row = ttk.Frame(body)
    button_row.pack(side="bottom", fill="x", pady=(8, 0))
    events = queue.Queue()
    state = {"busy": False, "facts": None, "url": None, "code": None, "image": None, "bridge": None, "copied": None, "selected": None}
    primary = ttk.Button(button_row, style="Primary.TButton")
    primary.pack(side="right")
    refresh = ttk.Button(button_row, text="Check again")
    refresh.pack(side="left")
    copy = ttk.Button(button_row, text="Copy private code")
    close = ttk.Button(button_row, text="Close", command=lambda: on_close())
    close.pack(side="right", padx=8)

    def update_button(*_):
        f = state["facts"]
        if not f or state["busy"]:
            primary.configure(state="disabled")
            return
        if state["bridge"] and state["bridge"].status() == "connected":
            primary.configure(text="Close phone connection", command=scan, state="normal")
            return
        if state["url"]:
            primary.configure(text="Open setup page", command=open_page, state="normal")
            return
        if state["code"]:
            primary.configure(text="Generate new code", command=start, state="normal")
            return
        action = action_plan(f, mode.get())
        if f["state"] == "complete":
            primary.configure(text="Open Bip Home", state="normal", command=lambda: webbrowser.open("http://127.0.0.1:8090/"))
        else:
            primary.configure(text=("Install Docker dependencies" if action == "dependencies" else
                                    "Continue setup" if f["state"] == "resume" else "Prepare Bip Home"),
                              command=start, state="normal" if action else "disabled")

    def clear_code():
        copied = state["copied"]
        if copied:
            try:
                if root.clipboard_get() == copied:
                    root.clipboard_clear()
            except tk.TclError:
                pass
        state.update(code=None, image=None, copied=None)
        qr.configure(image="")
        copy.pack_forget()

    def end_bridge():
        bridge = state["bridge"]
        if bridge:
            bridge.close()
            state["bridge"] = None
        clear_code()

    def scan():
        if state["busy"]:
            return
        end_bridge()
        state.update(url=None, code=None, image=None)
        qr.configure(image="")
        qr_text.configure(text="")
        copy.pack_forget()
        try:
            f = facts()
            state["facts"] = f
            summary.configure(text=f"Memory   {f['memory']:.1f} GiB     •     Free storage   {f['disk']:.1f} GiB\n"
                                   + ("Docker found" if f["docker"] else "Docker not installed")
                                   + "     •     " + ("SSH identity found" if f["ssh"] else "SSH not configured"))
            if f["state"] == "existing":
                status.configure(text="An existing or incomplete unrecognized installation was found. Fresh setup is disabled to protect your data.")
            elif f["state"] == "complete":
                status.configure(text="Bip Home is already installed. Open its existing local admin page; no new installation will be attempted.")
            elif f["state"] == "resume":
                status.configure(text="Resume your prepared setup. No data will be replaced.")
            elif not f["compatible"]:
                status.configure(text="This pilot needs 64-bit Linux, at least 4 GiB RAM and 40 GiB free at /opt.")
            elif not f["docker"]:
                status.configure(text="Bip can install Docker and Compose from your distribution's existing signed package repositories, after approval.")
            else:
                status.configure(text="Basic checks passed. The administrator check will verify Docker, existing services and ports.")
            phone.configure(state="normal" if f["ssh"] else "disabled")
            lan.configure(state="normal" if f["lan"] else "disabled")
            if (mode.get() == "phone" and not f["ssh"]) or (mode.get() == "lan" and not f["lan"]):
                mode.set("desktop")
        except (OSError, ValueError, StopIteration):
            state["facts"] = None
            status.configure(text="Could not read computer compatibility information.")
        update_button()

    def open_page():
        url = state["url"]
        if url and URL.fullmatch("BIP_DESKTOP_URL=" + url):
            if not webbrowser.open(url):
                status.configure(text="No browser was found. Install a local browser, then click Open setup page.")
            else:
                status.configure(text="Finish installation in your browser. Close the browser tab when you finish.")
                # The link is one-time. Do not keep or replay the private URL after launch.
                state["url"] = None
                update_button()

    def copy_code():
        code = state["code"]
        if not code:
            return
        root.clipboard_clear()
        root.clipboard_append(code)
        state["copied"] = code
        status.configure(text="Private code copied. Paste it into BipPlay or BipPic. Do not share it.")
        def clear():
            try:
                if root.clipboard_get() == code:
                    root.clipboard_clear()
            except tk.TclError:
                pass
        root.after(60000, clear)

    def start():
        f = state["facts"]
        if not f or state["busy"]:
            return
        action = action_plan(f, mode.get())
        if state["code"] and f["state"] == "resume":
            action = "resume-phone" if mode.get() == "phone" else "resume-desktop"
        if action not in ACTIONS:
            update_button()
            return
        if action == "dependencies":
            explanation = ("Install Docker Engine and Compose from the configured signed APT repositories? "
                           "The package manager may start Docker. Bip will refuse removals, existing engine changes and data conflicts. "
                           "No SSH server or router settings will be changed. Docker may configure local networking.")
        else:
            explanation = ("Prepare the Bip Home setup wizard on this computer? The admin page will listen only on 127.0.0.1. "
                           "Bip will not replace an existing installation. The media services are installed only after approval in the wizard.")
        if not messagebox.askyesno("Administrator approval", explanation, parent=root):
            return
        end_bridge()
        state.update(busy=True, url=None, code=None, image=None, selected=mode.get())
        qr.configure(image="")
        qr_text.configure(text="")
        copy.pack_forget()
        for widget in (primary, refresh, local, lan, phone, close):
            widget.configure(state="disabled")
        status.configure(text="Waiting for administrator approval, then preparing. Keep this window open.")
        progress.start(12)
        threading.Thread(target=run_action, args=(action, events), daemon=True).start()

    def show_code(code, direct):
        state["code"] = code
        try:
            png = subprocess.run(["/usr/bin/qrencode", "-t", "PNG", "-s", "3" if direct else "4", "-o", "-"],
                                 input=code.encode(), capture_output=True, check=True, timeout=10).stdout
            state["image"] = tk.PhotoImage(data=base64.b64encode(png))
            qr.configure(image=state["image"])
            qr_text.configure(text="Scan in BipPlay or BipPic → Set up a new Bip Home. Code expires in 10 minutes.")
        except (OSError, subprocess.SubprocessError, tk.TclError):
            qr_text.configure(text="QR rendering failed. Use Copy private code and paste it into your phone.")
        copy.configure(command=copy_code)
        copy.pack(side="left", padx=8)
        status.configure(text="Keep this window open while setting up on your phone." if direct else
                              "Scan this private setup code only with your own phone.")

    def poll():
        bridge = state["bridge"]
        if bridge:
            current = bridge.status()
            if current == "connected" and state["code"]:
                clear_code()
                qr_text.configure(text="")
                status.configure(text="Phone connected. Keep this window open until setup is finished.")
                update_button()
            elif current == "closed":
                end_bridge()
                qr_text.configure(text="")
                status.configure(text="The private session expired. Use Continue setup for a new code.")
                update_button()
        try:
            while True:
                _, rc, result, error = events.get_nowait()
                state["busy"] = False
                progress.stop()
                refresh.configure(state="normal")
                local.configure(state="normal")
                close.configure(state="normal")
                scan()
                if rc != 0:
                    status.configure(text=error)
                elif result[0] == "deps":
                    status.configure(text="Docker dependencies installed. Click Prepare Bip Home to continue.")
                elif result[0] == "url":
                    if state["selected"] == "lan":
                        try:
                            bridge = start_lan(result[1].split("token=", 1)[1])
                            state["bridge"] = bridge
                            show_code(bridge.code, True)
                        except (OSError, ValueError, subprocess.SubprocessError):
                            end_bridge()
                            state["url"] = result[1]
                            status.configure(text="Could not open a private Wi-Fi connection. Finish on this computer instead.")
                    else:
                        state["url"] = result[1]
                        status.configure(text="The private local setup page is ready. Open it to choose apps and configure your home.")
                elif result[0] == "phone":
                    show_code(result[1], False)
                update_button()
        except queue.Empty:
            pass
        root.after(100, poll)

    def on_close():
        if state["busy"]:
            messagebox.showinfo("Preparation in progress", "Wait for the preparation result before closing this window.", parent=root)
        else:
            end_bridge()
            root.destroy()

    refresh.configure(command=scan)
    root.protocol("WM_DELETE_WINDOW", on_close)
    mode.trace_add("write", update_button)
    scan()
    root.after(100, poll)
    # Isolated UI smoke tests may use --smoke; it opens no browser and performs no actions.
    import sys
    if sys.argv[1:] == ["--smoke"]:
        root.after(750, root.destroy)
    root.mainloop()


if __name__ == "__main__":
    main()
