"""Detect the actual Subiquity interactive serial-mode screen, not boot logs."""
from pathlib import Path
import re
import sys

def installer_ready(raw: str) -> bool:
    plain = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", raw)
    return all(marker in plain for marker in (
        "ubuntu-server ttyS0",
        "As the installer is running on a serial console",
        "Continue in rich mode",
        "Continue in basic mode",
    ))

if __name__ == "__main__":
    sys.exit(0 if installer_ready(Path(sys.argv[1]).read_text(errors="replace")) else 1)
