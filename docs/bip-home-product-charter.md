# Bip Home — Product and engineering charter

**Direction approved by the owner: sell a small, easy-to-use private home server; keep BipPic, BipPlay and Bip Home software free and open source.** This is a staged product roadmap, not a statement of commercial readiness.

## Product promise

A household owns and controls its memories, videos and server. The box is useful without a mandatory Bip-operated account, subscription, advertisements or analytics. Sell a preconfigured physical appliance, onboarding convenience, dependable hardware and optional support/storage services. Users may also self-host the software.

Before selling hardware or redistributing builds, review each project's license, notices, bundled dependencies/media, trademark use, distribution obligations and applicable product/consumer requirements. Do not assume open source means unrestricted redistribution.

## Appliance design requirements

- Local-first: offline/local operation remains available where the installed features support it; remote access is an explicit choice using supported modes.
- First boot: guide the owner to create credentials, pair over a trusted local route, configure storage and a recovery copy; explain any external service needed. Never ship shared administrator passwords or reusable pairing tokens.
- Private family onboarding: preserve passkeys, profile isolation, child and content controls, invites, device and vault permissions. Make secure actions clear without weakening the underlying checks.
- Recovery: distinguish original media, archives of settings/databases, off-box copies, integrity checks and actual restore tests. An appliance on one disk is not by itself a backup.
- Reliability: qualify storage health/failure, disk-full, power interruption, reboot, interrupted updates, network loss, time changes, restore onto replacement hardware, and long-term usability with realistic libraries.
- Maintainability: SBOM and component/version inventory, documented support window and vulnerability response, release/rollback procedures, owner-visible logs with secrets removed, reproducible acceptance records.
- Hardware: choose storage, thermal limits, power supply, performance and networking by measurements; no hardware SKU, pricing, warranty length, certification or performance claim is selected at this stage.

## Release architecture (target, not yet implemented)

GitHub is the source of public source code and official release artifacts. Bip Home is the family's local update manager. Android apps consume a compatible cache from the household server, using their existing authorized APIs. Optional direct signed APK downloads are the fallback.

A future manifest must bind **component, application ID, phone/TV target, release channel, version name, monotonic Android build number, SHA-256, signer identity and compatible server versions** to the reviewed release. Trust and signer allowlists are provisioned through an authenticated release process, not learned solely from an arbitrary download. Design signer rotation and rollback policy before implementing it. A filename, a tag, HTTPS, or an unsigned checksum file alone must not be described as signature verification. Do not invent build numbers from tags or substitute debug-signed APKs for installed production apps.

- Stable: explicitly approved, qualified artifact set; customers default to Stable. Preview: separate opt-in, used by owner/testers and never silently promoted. No mandatory cloud dependency for LAN usage or access to stored data.
- Existing Android signing keys stay with their authorized release system; never put private keys/passwords in Git, chat or the appliance. Build against the original application ID/signing lineage and validate in-place install on representative devices.
- Validate release metadata and actual APK identity, signing certificate, build/version and compatibility **before** updating cache files. Publish complete metadata and package together (avoid mixed old/new file pairs). Retain last-known-good artifacts and report missing/invalid/unavailable states explicitly. Android still enforces platform installation checks.
- Separate availability of a cached package from an installed device's version and from a verified-release claim. Server updates are a separate workflow from APK distribution; update the server only after qualified recovery prerequisites.
- No automatic migration of private BipPic/BipPic-Open or personal BipPlay/BipTube variants to public packages. Confirm matching IDs, key lineage, ownership and data models first.

## Incremental development gates

| Stage | Purpose | Release boundary |
| --- | --- | --- |
| 1–3 | UX and shared visual language | GitHub review branches; build + device acceptance |
| 4 | Release visibility and conservative archive prerequisite | Isolated test server, mocked faults; no production deployment |
| 5 | Authorized signed preview release | Verify actual artifacts/metadata, install existing app in place, test designated family devices and server |
| 6 | Stable/Preview update manager | Version manifest, independent verification, atomic cache publication, compatibility, failure/recovery tests |
| 7 | Appliance pilot | Factory onboarding/reset, backup/restore onto replacement, disk/power/network failure, security review, owner documentation |
| 8 | Commercial release | Hardware qualification, licensing and supply-chain review, support and warranty model, owner approval |

Keep this charter as a roadmap, not a request to build all stages at once. Treat preview and stable branches, signing, production server changes and commercial release as separate approval gates.
