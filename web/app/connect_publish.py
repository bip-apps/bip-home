"""Opt-in, foreground LAN discovery pilot. No authentication or pairing."""
from __future__ import annotations

import argparse
import http.client
import ipaddress
import json
import re
import ssl
import sys
import time
import uuid
from urllib.parse import urlsplit
from connect_cli import discovery_plan


def service_spec(catalog, label):
    record = discovery_plan(catalog)
    if not record["publishable"]:
        raise ValueError("No unambiguous local services to announce.")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 -]{0,39}", label):
        raise ValueError("Use a short, non-sensitive display name (letters, digits, spaces or hyphens).")
    origins = [r["origin"] for s in catalog["services"] for r in s["routes"] if r["mode"] == "lan"]
    host = urlsplit(origins[0]).hostname
    if not isinstance(ipaddress.ip_address(host), ipaddress.IPv4Address):
        raise ValueError("The first publisher pilot supports IPv4 LAN only.")
    return host, origins, record


def healthy(origins, cert):
    # The LAN certificate must be trusted from the local installation, not mDNS.
    # No redirects, credentials, or unverified HTTPS.
    try:
        ctx = ssl.create_default_context(cafile=cert)
        for origin in origins:
            u = urlsplit(origin)
            conn = http.client.HTTPSConnection(u.hostname, u.port or 443, context=ctx, timeout=3)
            try:
                conn.request("GET", "/health")
                r = conn.getresponse()
                if not 200 <= r.status < 300:
                    return False
            finally:
                conn.close()
        return True
    except (OSError, ValueError, http.client.HTTPException):
        return False


def run(catalog, label, cert):
    host, origins, record = service_spec(catalog, label)
    if not healthy(origins, cert):
        raise ValueError("Local services didn't pass verified HTTPS health checks. Nothing was announced.")
    try:
        from zeroconf import IPVersion, ServiceInfo, Zeroconf
    except ImportError as exc:
        raise ValueError("The optional zeroconf package must be installed in the development environment.") from exc
    service_type = record["serviceType"] + ".local."
    suffix = uuid.uuid4().hex[:8]
    # Only the selected LAN interface is used; no Tailscale or public DNS.
    zc = Zeroconf(interfaces=[host], ip_version=IPVersion.V4Only)
    info = ServiceInfo(
        service_type,
        f"{label}-{suffix}.{service_type}",
        addresses=[ipaddress.IPv4Address(host).packed],
        port=record["port"],
        properties=record["txt"],
        server=f"bip-{suffix}.local.",
    )
    registered = False
    try:
        zc.register_service(info, allow_name_change=True)
        registered = True
        print("Local Bip Home discovery pilot active. Ctrl-C to stop. No access is granted.", flush=True)
        while True:
            time.sleep(15)
            if not healthy(origins, cert):
                print("Local services are no longer healthy; withdrawing announcement.", flush=True)
                return
    except KeyboardInterrupt:
        return
    finally:
        try:
            if registered:
                zc.unregister_service(info)
        finally:
            zc.close()


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--cert", required=True)
    p.add_argument("--label", default="Bip Home")
    a = p.parse_args()
    raw = sys.stdin.read(65537)
    if len(raw) > 65536:
        sys.exit("Catalog too large")
    try:
        run(json.loads(raw), a.label, a.cert)
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(str(exc))
