# Bip Experience 2.0 — server UX (initial slice)

Bip Home is the administration application for the family home server. It should have the same calm, privacy-first design language as BipPic and BipPlay, but keep its own yellow action accent; app cards retain their blue and cyan accents.

This first change keeps every existing tab, authentication mechanism, setup/access path, worker and command. It improves the dashboard, health report and archive wording. An installed app is not necessarily running, a recent archive attempt is not necessarily complete, and a settings/database archive is not a verified copy of the original photos. The dashboard does not claim restore verification.

Future increments, after qualification:
- Explicit per-service liveness, last check time, and retry from the existing authenticated data without exposing private endpoints or credentials.
- Backups: distinguish archive attempt, successful copy, original-photo copy, verification, and recovery-kit readiness. Audit backup coverage (including stopped services and archive failures) before presenting any stronger success claim.
- Device and family management: common terminology across Bip apps, preserve existing QR pairing and approval semantics.
- Storage and recovery: distinguish storage location/free capacity from completeness, make recovery steps visible; do not automatically delete media.
- Updates: current and available versions, staged progress and existing rollback result; no change to update policy.
- BipPic's web viewer is a separate consumer-facing interface, not the server administrator. BipPlay exposes server APIs, not a separate browser administrator in the reviewed repository; surface only authorized health information in Bip Home and retain existing permissions.
- Responsive desktop, phone, tablet; keyboard focus and a11y checks; no remote JS, fonts, trackers or new cloud dependency.

Release only after review, existing server regression tests, and a real test-server/phone/TV evaluation. Do not deploy to a working family server from this branch.
