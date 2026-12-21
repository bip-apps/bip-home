# Bip signing and release policy (review proposal)

This policy applies to Bip mobile/TV apps and the Bip Home update service. It separates software distribution from device-local data and prevents a green compile-only build from being mistaken for an installable update. It does not change any current production service or signing credentials.

## Package identity and signing

- Maintain a release register for each application ID and distribution edition, including Android package name, trusted public certificate SHA-256, last qualified build number, source repository, and authorized signing environment. Debug and deployment-specific editions are separate identities.
- Preserve the original signing identity for installed applications. Never replace an existing key or offer an APK under the wrong package or certificate. Do not work around an Android signature refusal by uninstalling user applications.
- Keep private keys and passwords in an authorized, isolated release environment or vetted signing service. No private signing material on household distribution servers, in source control, in APK evidence, or in chat.
- The owner maintains at least two encrypted recovery copies under independent storage control, with passwords or recovery material stored separately. Inventory backup locations without disclosing secret contents. Verify recovery offline by signing a disposable test APK and comparing its public certificate with the trusted release register.
- Export and record the **public certificate fingerprint**, not the private key, from an existing trusted release. A fingerprint can identify matching recovered keys but cannot recreate a missing key.
- If an original key is unavailable, suspend signed updates for that identity while development and tests continue. A deliberately approved migration to a new app identity is a separate project with a data-export/import and user communication plan.

## Build and admission

1. Build from a reviewed, immutable source commit. Pin/record the verifier tool version and build environment. Validate the configured signing alias's public certificate before the release build.
2. Run relevant mobile/TV and server test suites. Distinguish compile/test evidence from signed-update qualification; missing release credentials must be reported explicitly and must not permit release publication.
3. Verify the actual output APK using Android SDK tools: verified signature, exactly one expected signer, exact application ID, expected versionCode/versionName, and strictly increasing versionCode for the intended installed baseline. Refuse unparseable or ambiguous verifier output; do not disable the gate.
4. Record originating CI run/commit, artifact identity, candidate SHA-256, baseline and trusted certificate, and verification result. Store the qualified candidate in an isolated staging directory, never directly in the live update cache. See [preview release preflight](preview-release-preflight.md).
5. Test an in-place update on a designated phone and TV where applicable. Preserve settings and user data; confirm connectivity, critical workflows, and server-version compatibility. A successful compilation or cryptographic check does not establish physical-device acceptance.

## Distribution through Bip Home (target architecture)

- GitHub or an equivalent release store distributes versioned immutable artifacts. Bip Home is the local delivery point and caches only admitted packages.
- Default to Stable. Preview is an explicit opt-in for designated users/devices and clearly distinguished from Stable. Do not automatically promote a preview.
- Future authenticated release manifests bind package, edition, channel, version, artifact SHA-256, trusted signing certificate, minimum server/API compatibility, and release provenance. Verify the manifest against a separately trusted release authorization key before accepting it.
- Admit the package and manifest together, perform atomic publication, preserve the last known good qualified release, and refuse mismatched, incomplete or stale packages. Keep signing itself outside the distribution server.
- Android generally will not accept downgrades in-place. Retaining older files is useful for investigation and recovery, but a user-safe recovery normally requires a newly qualified forward-version fix, not automatically reinstalling a lower version.
- Record the owner approval and actual device acceptance for promotion. An unavailable release input or interrupted download must leave the previous stable cache working.

## Completion records

For every app/edition and release, track source SHA, CI status, signing availability, package/version, trusted certificate match, actual APK hash, isolated staging result, phone/TV acceptance, compatible server version, and channel/deployment decision. Pending items remain pending; no green release claim until the relevant gates are satisfied.

The automated signing backup/recovery workflow, authenticated update manifest, atomic publishing and channel selection are future implementation work. The Stage 5 preflight tool performs offline APK admission only.
