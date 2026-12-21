# Bip Experience 2.0 — Stage 2 acceptance (server)

Development candidate, admin presentation only. Existing endpoints, jobs, retention, storage and authentication are unchanged.

- Run `node --check web/app/static/app.js`, `node web/tests/test_dashboard.cjs` and `bash tests/doctor_archive.sh`.
- [ ] On a test server, open Backups; verify the archive card refreshes from live facts. Simulate a failed read: status is unknown, not stale OK.
- [ ] With multiple test friend destinations, confirm no copy, copy failure, no check, failed check, old check, and recent reported OK display correctly. A report is not a full restore test.
- [ ] Confirm 'Copy to all friends now' and 'Check all friend copies' retain the existing all-destination jobs; use only test destinations. Verify recovery-kit and invite flows are unchanged.
- [ ] Browser phone and desktop layouts: inspect the archive card, the friend cards and action scopes.

## Follow-up engineering risk (not changed in Stage 2)

The existing archive producer in `lib/backup.sh` can skip a configured stopped service and does not explicitly count every settings/file archive or final tar/rename failure in its result. The recorded status is therefore not proof of archive coverage or recoverability. Before changing production backup behavior, build a separate mocked fault-injection suite for missing/stopped services, copy/tar/publish failures, retention preservation, and restore verification. Keep this separate from the UX change; test automatic update's backup prerequisite as well.
