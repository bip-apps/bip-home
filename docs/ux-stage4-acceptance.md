# Bip Experience 2.0 — Stage 4: archive guard and update visibility

## Established from source review

- BipPic phone's /family/app needs BipPic.apk and version.json (versionCode, versionName) in the configured BipPic app folder. The present bippic_fetch_apk uses GitHub's stable/latest endpoint and only downloads the APK; it does not generate the required metadata. A preview branch or passing debug CI cannot be advertised as a signed update.
- BipPlay's /app/update reads /data/updates/phone.json + phone.apk, or tv.json + tv.apk (version, build). Bip Home maps /data to its Docker named volume, not a guessed host folder.
- The public repos have existing GitHub preview releases; this candidate does not publish new ones. The original signing system and installed app identities must be confirmed before in-place installation.
- The old archive code skipped stopped configured services and ignored some copies/tars/final publication errors. It could mark OK or prune earlier archives after an incomplete attempt. The self-update also ran before its archive prerequisite.

## Implemented

- Fixed-path read-only local cache inventory in existing authenticated admin facts. It distinguishes missing files, APK-only, metadata-only, invalid, unknown and both present. The BipPic TV inventory is explicitly not reported. No external download, signature claim, new endpoint, device tracking, new service, key or permission. No fake release version or device install status.
- Archive workspace/lock is private; known required settings/services, database outputs, collected tar files and final readable archive are checked. A failure before publication leaves earlier archives unchanged. Publish only after collection succeeds, then apply retention. Attempt markers distinguish incomplete/interrupted and reported OK. The archive is not a restore test, nor a copy of the photo originals.
- A completed archive must be reported before changing server software (including bip-home itself); failed prerequisites stop noninteractive and manual updates. A second archive can run after self-update re-execution. Health/rollback messages no longer promise guaranteed recovery.
- The existing raw Git checkout update strategy and production APK publishers are **not** replaced here. Stable/Preview selection, signed metadata generation, trust verification and actual device versions are subsequent gates.

## Isolated checks

From the repository root:

    bash tests/backup.sh
    bash tests/update_gate.sh
    bash tests/apk_cache.sh
    bash tests/doctor_archive.sh
    bash tests/update.sh
    node --check web/app/static/app.js
    node web/tests/test_dashboard.cjs
    node web/tests/test_design.cjs
    python -m pytest web/tests/test_runner.py web/tests/test_server.py

The new shell tests use temporary data, mocked Docker outputs and fault injection; they do not run real server jobs.

## Required before merge/release

1. Run on a disposable test server configured with both apps, then BipPic-only and BipPlay-only, LAN-only and remote access. Test real database dumps, expired/stopped containers, live file changes, disk full/permission loss, interrupted archive and concurrent cron. The stricter archive guard intentionally stops an update when a configured required component cannot be collected. Investigate false failures rather than bypassing it.
2. Restore a completed archive and separate photo copy to an isolated replacement server. Verify real photos, videos, identity/passkeys, family profiles and settings. Existing live Pocket ID file tar is not a transactional database backup and may need further engineering; do not claim restore qualification until tested.
3. Check the admin page at phone/desktop widths, with absent/broken/valid cache metadata and an offline Docker service. Verify displayed evidence does not imply installed device versions, signature trust or a newer release. Repeat Stage 2–3 device acceptance.
4. On the authorized signing/build machine, identify the current phone/TV application IDs, release key lineage and build numbers. Build the reviewed APKs with the same signing identity, generate metadata from **actual artifacts**, verify certificates and build numbers, test in-place update. No debug-key substitution or uninstall.
5. Use a tested cache publisher to make APK + matching metadata available to the intended test household. Do not expose keys or secrets; no automatic production update or customer distribution from this branch.
