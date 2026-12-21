#!/usr/bin/env python3
"""Offline admission checks for an already-signed APK; never deploys or signs."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from dataclasses import asdict, dataclass

LAYOUTS = {
    "bippic-phone": ("BipPic.apk", "version.json"),
    "bippic-tv": ("BipPic-TV.apk", None),
    "bipplay-phone": ("phone.apk", "phone.json"),
    "bipplay-tv": ("tv.apk", "tv.json"),
}
HEX64 = re.compile(r"[0-9a-f]{64}")
COMMIT = re.compile(r"[0-9a-f]{40}")
VERSION = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+\-]{0,79}")
PACKAGE = re.compile(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+")
SIGNER = re.compile(r"^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})\s*$", re.M)
BADGING = re.compile(
    r"^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'(?:\s|$)", re.M
)


class Rejected(ValueError):
    """The input cannot qualify as a same-identity update."""


@dataclass(frozen=True)
class Apk:
    package: str
    version_code: int
    version_name: str
    signer_sha256: str
    sha256: str
    size_bytes: int


def digest(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def run_checked(command: list[str]) -> str:
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=120, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise Rejected(f"Android SDK tool failed: {Path(command[0]).name}") from exc
    if result.returncode:
        raise Rejected(f"Android SDK verification failed: {Path(command[0]).name}")
    return result.stdout


def inspect_apk(path: Path, apksigner: str, aapt2: str) -> Apk:
    signed = run_checked([apksigner, "verify", "--verbose", "--print-certs", str(path)])
    signers = SIGNER.findall(signed)
    if len(signers) != 1:
        raise Rejected("Exactly one verifiable APK signer is required.")
    if re.search(r"^Signer #\d+ certificate DN:.*CN=Android Debug", signed, re.M | re.I):
        raise Rejected("Debug signing certificates cannot be used for release admission.")
    badging = run_checked([aapt2, "dump", "badging", str(path)])
    packages = BADGING.findall(badging)
    if len(packages) != 1:
        raise Rejected("Exactly one parseable APK package record is required.")
    package, raw_code, version = packages[0]
    code = int(raw_code)
    if not PACKAGE.fullmatch(package) or not VERSION.fullmatch(version) or not 0 < code <= 2_100_000_000:
        raise Rejected("APK package or version metadata is unsupported.")
    return Apk(package, code, version, signers[0].lower(), digest(path), path.stat().st_size)


def check_identity(baseline: Apk, candidate: Apk, package: str, installed_build: int, pin: str) -> None:
    if not PACKAGE.fullmatch(package) or not HEX64.fullmatch(pin):
        raise Rejected("A valid expected package and trusted certificate SHA-256 are required.")
    if baseline.package != package or candidate.package != package:
        raise Rejected("The baseline and candidate must match the expected installed package.")
    if baseline.signer_sha256 != pin or candidate.signer_sha256 != pin:
        raise Rejected("The APK certificate does not match the independently trusted release pin.")
    if baseline.version_code != installed_build:
        raise Rejected("Baseline APK versionCode differs from the reported installed build.")
    if candidate.version_code <= installed_build:
        raise Rejected("Candidate versionCode must strictly increase.")


def write_json(path: Path, value: dict) -> None:
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def prepare(*, baseline_path: Path, candidate_path: Path, package: str, installed_build: int,
            pin: str, source_commit: str, layout: str, output: Path,
            apksigner: str, aapt2: str) -> dict:
    pin = pin.replace(":", "").lower()
    if layout not in LAYOUTS or not COMMIT.fullmatch(source_commit):
        raise Rejected("A known layout and full source commit SHA are required.")
    if output.exists() or output.is_symlink():
        raise Rejected("Output already exists; never overwrite an APK cache.")
    if not output.parent.is_dir():
        raise Rejected("Create a separate staging parent directory first.")
    apk_name, metadata_name = LAYOUTS[layout]
    with tempfile.TemporaryDirectory(prefix=".bip-preview-", dir=output.parent) as td:
        temporary = Path(td)
        original = temporary / "baseline.apk"
        staged = temporary / "candidate.apk"
        shutil.copyfile(baseline_path, original)
        shutil.copyfile(candidate_path, staged)
        baseline = inspect_apk(original, apksigner, aapt2)
        candidate = inspect_apk(staged, apksigner, aapt2)
        check_identity(baseline, candidate, package, installed_build, pin)
        evidence = {
            "channel": "preview", "layout": layout, "package": package,
            "source_commit_operator_supplied": source_commit,
            "installed_build_operator_supplied": installed_build,
            "baseline": asdict(baseline), "candidate": asdict(candidate),
            "device_acceptance": "pending", "deployment": "not_performed",
            "signature_scope": "one matching signer; no key rotation or multi-signer admission",
        }
        # Reserve a brand-new directory only after all validation succeeds. Never edit live files.
        output.mkdir(mode=0o700, exist_ok=False)
        try:
            final = output / apk_name
            shutil.copyfile(staged, final)
            if digest(final) != candidate.sha256:
                raise Rejected("Staged artifact changed while copying.")
            if metadata_name:
                if layout == "bippic-phone":
                    metadata = {"versionName": candidate.version_name, "versionCode": candidate.version_code,
                                "sha256": candidate.sha256}
                else:
                    metadata = {"version": candidate.version_name, "build": candidate.version_code,
                                "sha256": candidate.sha256}
                write_json(output / metadata_name, metadata)
            # Evidence is the completion marker; its existence is not device qualification.
            write_json(output / "release-evidence.json", evidence)
        except BaseException:
            shutil.rmtree(output)
            raise
    return evidence


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True, help="Trusted installed-version APK")
    parser.add_argument("--candidate", type=Path, required=True, help="Newly built, already signed APK")
    parser.add_argument("--package", required=True, help="Expected installed Android package ID")
    parser.add_argument("--installed-build", type=int, required=True, help="Observed installed versionCode")
    parser.add_argument("--certificate-sha256", required=True, help="Independently trusted release certificate fingerprint")
    parser.add_argument("--source-commit", required=True, help="Operator-supplied, full source commit")
    parser.add_argument("--layout", choices=LAYOUTS, required=True)
    parser.add_argument("--output", type=Path, required=True, help="New isolated staging directory; not a live cache")
    parser.add_argument("--apksigner", default="apksigner", help="Android SDK apksigner executable")
    parser.add_argument("--aapt2", default="aapt2", help="Android SDK aapt2 executable")
    args = parser.parse_args()
    try:
        evidence = prepare(baseline_path=args.baseline, candidate_path=args.candidate,
                           package=args.package, installed_build=args.installed_build,
                           pin=args.certificate_sha256, source_commit=args.source_commit,
                           layout=args.layout, output=args.output, apksigner=args.apksigner, aapt2=args.aapt2)
    except (Rejected, OSError) as exc:
        parser.exit(1, f"Preview rejected: {exc}\n")
    print(json.dumps({"output": str(args.output), "candidate": evidence["candidate"],
                      "device_acceptance": "pending", "deployment": "not_performed"}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
