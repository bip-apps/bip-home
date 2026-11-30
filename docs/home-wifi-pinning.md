# Home Wi-Fi only: certificate pinning (spec for the apps)

Status: **server side done in bip-home 0.1; app side not implemented yet** (BipPlay and BipPic).

## Why

BipPlay and BipPic talk to the home server over HTTPS only. On the home network there's no public name, so no
publicly trusted certificate. bip-home makes its own certificate, and the pairing QR code tells the app exactly which
certificate to trust: its SHA-256 fingerprint. The app then trusts **that one certificate for that one address**
(pinning), and nothing else changes.

## What the server does

- `bip access add lan` (or answer 1 at install) makes a self-signed certificate:
  EC P-256, valid 10 years, `subjectAltName = IP:<home address>, DNS:<hostname>.local, DNS:<hostname>`,
  `extendedKeyUsage = serverAuth`. Files: `/opt/bip-home/certs/lan.crt` and `lan.key`.
- Caddy serves it on the home address: BipPlay on port **7443**, BipPic (Immich + BipPic paths) on port **7444**.
- A new certificate is made only if the home address changes (then the fingerprint changes and devices must pair again).

## The pairing link

BipPlay's pairing link gains one parameter, in the fragment (never sent over the network):

```
https://192.0.2.10:7443/pair#c=K7QFM2XD&fp=<64 lowercase hex chars>
```

- `fp` = SHA-256 of the certificate in **DER** form, lowercase hex, no colons. Same as
  `openssl x509 -in lan.crt -outform DER | openssl dgst -sha256`.
- `c` (code) and the other existing parameters (`l=`) are unchanged.
- BipPic: `bip info` prints the address (`https://<home address>:7444`) and the same fingerprint. BipPic has no
  pairing QR yet; a `bippic://` link or a field "certificate fingerprint" in the server address screen is needed.

## What the apps must do

1. When a pairing link (or address) carries `fp`, store it with the server address.
2. For requests to that exact host:port, use a TLS trust manager that accepts **only** a leaf certificate whose
   DER SHA-256 equals the stored `fp` (ignore the chain, validity dates and hostname checks for that host only; keep
   normal validation for every other host). On Android/OkHttp: a custom `X509TrustManager` + `HostnameVerifier` scoped
   to that host (OkHttp's `CertificatePinner` alone is not enough: it pins *in addition to* normal validation, which
   fails for a self-signed certificate).
3. If the fingerprint doesn't match: refuse, and tell the user "the server's certificate changed; scan a new QR code
   from `bip pair`".
4. Video/photo players (ExoPlayer, image loaders) must use the same HTTP client, or they will fail on that host.
5. Without `fp`, behaviour is unchanged (normal HTTPS validation).

Minimum app versions: BipPlay **0.20.0**, BipPic **0.6.0**.
