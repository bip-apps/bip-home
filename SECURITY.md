# Security policy

## Reporting a vulnerability

Please report security problems **privately**, not in a public issue:

**<https://github.com/bip-apps/bip-home/security/advisories/new>** (GitHub's "Report a
vulnerability" form; you need a GitHub account).

Please include:

- what the problem is and what an attacker could do with it;
- the bip-home version (`bip version`) and your Linux version;
- steps to reproduce it, if you can.

**Do not include personal data or secrets**: no files from `/opt/bip-home/secrets`, `bip.conf` or
backups, no tokens, passwords, keys, invite or pairing codes, real addresses, domain names, emails
or logs that contain them. Replace them with examples (`photos.example.org`, `TOKEN`).

The bip-apps contributors are volunteers. We will read every report, answer as soon as we can, and
fix confirmed problems in a new release. Please give us reasonable time to publish a fix before you
talk about the problem publicly. We are happy to credit you in the release notes if you wish.

## Supported versions

Only the **latest version** (the `main` branch, which `bip update` installs) gets security fixes.
Please check that the problem still exists there before reporting.

## Scope

In scope: this repository (installer, `bip` command, admin page and its helper, Bip box files).

Not in scope: problems in the programs bip-home installs (BipPlay and BipPic have their own
`SECURITY.md`; Immich, Pocket ID, Docker, Tailscale, Caddy and cloudflared have their own projects),
and a setup changed by hand against the README (for example a port opened on the router).

Other concerns: see [LEGAL.md](LEGAL.md).
