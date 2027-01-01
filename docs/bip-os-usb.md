# Bip OS USB installer — unsigned development preview

This hybrid ISO is a development installation-media prototype for 64-bit Intel
and AMD PCs/mini-PCs. It uses the verified Ubuntu Server 24.04.5 LTS installer
and retains its manual, interactive installation and storage screens. The Bip
Home development setup package is staged in /bip on the media, NOT installed
or executed by the installer. No public OS release or physical-disk validation
has occurred. Do not deploy this unsigned development image on a working PC.

## Planned customer installation

1. Back up the USB stick and any computer disks. Use an empty USB stick of
   at least 8 GiB, a supported x86-64 PC/mini-PC, Ethernet, at least 4 GiB of
   RAM, and a dedicated system disk (64 GiB or larger recommended).
2. For the future signed and hardware-validated release, download the ISO and
   verify its signed release manifest and SHA-256. Write the ISO using a trusted
   USB image writer (e.g. Rufus or balenaEtcher), selecting the USB by its
   model/capacity/serial. Writing an ISO overwrites the selected USB drive.
   Never select the PC system drive or another data drive.
3. On the target PC, disconnect external data/backup drives where practical
   and boot the USB from the firmware boot menu. Prefer UEFI. The development
   image is not Secure Boot validated; do not weaken firmware security to
   force it to start.
4. Select "Bip OS - install Ubuntu Server (manual disk selection)". The
   standard Ubuntu installer asks for language, network, storage and a unique
   administrator account. There is no unattended installation. Inspect the
   drive model, capacity and serial; explicitly select the intended system
   disk and review every partition before confirming. Installation can erase
   that disk. Cancel if there is any ambiguity. No preservation is guaranteed
   for a selected disk. Existing Ubuntu users should use Bip Home software
   instead of reimaging a working machine.
5. Once the signed release has been validated, the intended workflow is to
   boot from the new system disk, remove the installer USB, run the verified
   Bip Home setup package and complete private phone activation. The
   development prototype does NOT yet automatically perform this step.
   The /bip directory contains the generic setup .deb, ownership listener
   source, first-boot lifecycle code/unit (not enabled), build metadata,
   documentation and SHA256SUMS for inspection only.

## QA evidence

The GitHub workflow verifies the original Ubuntu image signature and checksum,
remasters the ISO without an unattended seed or installer commands, checks the
BIOS and UEFI hybrid boot records, extracts and checks the staged payload,
then boots the image as a read-only USB device in an isolated VM with no
installation target disk or NIC. It does not perform a full installation.
The output checksum verifies corruption only; it is not a signed Bip release.
