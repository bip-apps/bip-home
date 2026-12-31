"""Read-only Bip Home connection planning CLI. No network, secrets or changes."""
from __future__ import annotations

import json
import sys
from urllib.parse import urlsplit
from server import connect_plan, parse_emits


def discovery_plan(catalog):
    """Preview a local-only DNS-SD service; never publish or identify a household.

    The installer will provision a persistent random public installation ID and
    a friendly label when the publisher is enabled in a future integration.
    The service address is resolved from DNS-SD, never from TXT data.
    """
    ports = {}
    hosts = set()
    for service in catalog["services"]:
        for route in service["routes"]:
            if route["mode"] == "lan":
                u = urlsplit(route["origin"])
                ports[service["app"]] = u.port or 443
                hosts.add(u.hostname)
    if not catalog["setupComplete"] or not ports or len(hosts) != 1:
        return {"publishable": False, "reason": "no_unambiguous_local_routes",
                "publishingEnabled": False}
    return {
        "publishable": True, "publishingEnabled": False,
        "scope": "local-link", "serviceType": "_bip-home._tcp",
        "port": ports.get("bipplay") or ports["bippic"],
        "txt": {"v": "1", **{a + "_port": str(p) for a, p in ports.items()}},
        "requiresPairing": True,
    }


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("catalog", "discovery-plan"):
        raise SystemExit("Usage: connect_cli.py catalog|discovery-plan")
    raw = sys.stdin.read(65537)
    if len(raw) > 65536:
        raise SystemExit("Connection facts too large")
    plan = connect_plan(parse_emits(raw))
    result = plan if sys.argv[1] == "catalog" else discovery_plan(plan)
    print(json.dumps(result, indent=2))
