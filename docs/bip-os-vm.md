# Bip OS development VM: build and acceptance

This milestone is a generic, file-backed x86-64 VM prototype. No physical
disk installer, public signed Bip OS release, owner enrollment service, or
working phone-based appliance setup is provided by this image.

## Build

The branch's Bip OS development VM GitHub Actions workflow runs on a
disposable Ubuntu 24.04 runner, not on a user's existing home server. It:

1. Verifies the exact dated Ubuntu Server cloud-image SHA256SUMS signature
   using Canonical's pinned cloud-image signing fingerprint, ensures the
   unique manifest entry matches the profile, then hashes the downloaded file.
2. Converts the vendor QCOW2 to a separate file, builds the committed Bip
   Home setup package, stages (does not install) it and the ownership core.
   Offline guest customization disables cloud-init and SSH, locks default
   interactive accounts, removes SSH host keys and resets machine identity.
3. Checks the image and creates a compressed QCOW2 and SHA256SUMS manifest.
4. Boots it in an isolated UEFI QEMU VM, with no network or physical drives.
   Guest writes use a snapshot. The boot-check service verifies the staged
   manifest, OS/architecture, restricted services and unpersonalized state.
   The harness requires the current source commit in the serial boot marker
   and re-verifies the unchanged image after shutdown.
5. Uploads the unsigned **development-only** artifact only after successful
   build and boot acceptance. Diagnostics may be uploaded on failure.
   The artifact expires after three days, and is not a GitHub Release.

## Inspect

Open the branch's GitHub Actions run and check the Build and Boot steps.
If successful, download the artifact, unpack it, and run
`sha256sum --check --strict SHA256SUMS` in the unpacked directory.
Inspect build.json and BOOT-VERIFIED.txt for the exact source commit.
These checks detect corruption; they are not a Bip release signature.
The image has no interactive login, installed Home service, or network
claim endpoint. It is for isolated QA only; do not flash it onto a USB
drive or install it on an existing system.

## Remaining acceptance gates

Sign the Bip release manifest and payload, provision a unique per-unit
identity privately, boot the unprivileged authenticated discovery/claim
service and integrate phone authorization with the local setup helper.
Verify recovery, updates, storage preservation, real phone/TV and physical
mini-PC hardware before any public appliance image. ARM64 is separate.
