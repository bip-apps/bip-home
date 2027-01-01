# Bip Connect Core — development contract

Bip Home is the server product. BipPlay (also branded BipTube in family
builds) and BipPic embed one connection workflow. There is no standalone
Bip Connect app. Public builds ship without personal server addresses.

## Implemented in this development checkout

- Authenticated, read-only GET /api/connect and bip connect catalog.
- Local-first validated HTTPS service origins: LAN, Tailscale, optional
  domain. No credential, invitation, email or raw helper output in the catalog.
- Bip Home dashboard actions and connection screen prioritize Wi-Fi.
- bip connect discovery-plan previews a local-link DNS-SD record. An optional,
  foreground discovery-run pilot advertises only on the configured IPv4 LAN
  interface after verifying the local TLS certificate and service health.
  Requires zeroconf in a development Python environment. Ctrl-C withdraws it.
  Nothing starts automatically or uses mDNS as authorization. The stable ID,
  service lifecycle and trusted reconnect protocol still need integration.
- Configured routes are explicitly not described as healthy/reachable.

The admin interface is currently LAN-only HTTP, as in the existing release.
Secure transport for admin sign-in is a release gate, not a claim that
LAN traffic is inherently trustworthy. Do not expose the admin port outside
the trusted home network. Never suppress TLS verification for app traffic.

## Next integration contract

1. On an opted-in Bip Home LAN interface, publish _bip-home._tcp via DNS-SD.
   TXT carries protocol version, opaque random persistent installation ID,
   friendly operator-chosen name and TLS app ports; no usernames, token,
   private URL, public-domain/remote-route hints or admin port. Discovery
   metadata is untrusted. Only advertise an installed and healthy service.
   Use platform DNS-SD/Avahi; limit to the intended LAN. Delete the
   advertisement on service failure, access removal or uninstall.
2. Android/TV browses using platform NSD on the active local network.
   Never sweep address ranges. Deduplicate candidates by identity only
   after authentication; do not autojoin a discovered endpoint.
3. Bootstrap trust with a one-use, expiring invitation or owner-approved
   pairing, and validate the TLS certificate (invite-bound pin for private
   LAN certs, standard hostname validation otherwise). Changed pins
   require re-verification. Never trust a pin only from mDNS.
4. After authenticated pairing, receive the trusted multi-route catalog
   over the authenticated connection. Try LAN, then saved/authorized
   Tailscale or optional domain, retry boundedly and use cached content
   offline. Never send tokens to an unverified origin. A first-time remote
   user uses a signed/approved invite; do not scan arbitrary tailnet peers.
5. Use per-device, revocable credentials scoped to circle, service and
   role. Existing full-household pairing is compatibility-only.
6. Shared circle IDs and server-enforced grants cover named custom
   circles, with Family/Friends/Guests as editable initial templates.
   Default content private, no administration simply by membership,
   no automatic sensitive metadata/history sharing. Child outside-circle
   sharing needs parent approval; exported copies cannot be revoked.

## Release gates

Fresh Bip Home installation, LAN-only without a domain, multiple discovered
homes, hostile advertisements, stale/changed certificate, network change,
Tailscale remote reconnect, both products on phone and TV, revoked device
and circle privileges, offline usability, existing-data migration and
rollback. Public export must not contain any family names, endpoints or
keys. No deployment or release until these tests pass.
