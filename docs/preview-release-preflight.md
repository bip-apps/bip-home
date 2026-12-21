# Signed preview preparation — Stage 5 (review only)

GitHub is the public source and artifact distribution point. The household server is the local
update delivery point. The owner chooses Stable (default) or Preview (opt-in). Do not publish an
APK merely because a build ran or has a familiar filename. Do not install a public package over a
different family package, re-sign it with another key, or uninstall a working app to make an update fit.

## Before preparing an update

1. Obtain the exact installed application's package ID and versionCode (Android app info/ADB on the
   designated test device). Obtain an authorized baseline APK for **that installed build**.
2. Confirm the expected certificate SHA-256 fingerprint from an independently trusted release record
   or an authenticated owner-approved certificate. Do not trust a pin supplied by an arbitrary APK.
3. Build the reviewed source with the original authorized signing environment. Keep signing secrets
   in that environment; do not send them to a household server or a chat.
4. Use Python 3.11+ and the Android SDK build-tools `apksigner` and `aapt2` on the release workstation.
   The script checks APK signatures, package identities, one matching signer, manifest build/version
   values, strictly increasing build relative to the installed baseline, and the actual file hash.
   Debug certificates and multiple signers are refused. Key-rotation lineages are not supported by
   this initial strict verifier.

## Prepare an isolated directory

Example for a public BipPic phone release (replace the baseline/candidate files, observed build,
trusted pin and source commit with the actual approved values):

```sh
mkdir -p "$HOME/bip-preview-staging"
python3 tools/prepare_preview.py \
  --baseline /path/to/installed-version.apk \
  --candidate /path/to/new-signed.apk \
  --package app.bippic \
  --installed-build 123 \
  --certificate-sha256 "$TRUSTED_CERT_SHA256" \
  --source-commit "$REVIEWED_COMMIT_SHA" \
  --layout bippic-phone \
  --output "$HOME/bip-preview-staging/bippic-phone-preview" \
  --apksigner /path/to/android-sdk/build-tools/version/apksigner \
  --aapt2 /path/to/android-sdk/build-tools/version/aapt2
```

Use a private, operator-controlled staging parent, **not a live server data directory**. Output must
not already exist. The candidate is copied and examined in an isolated temporary directory first.
The new staging directory includes an APK, appropriate cache-shaped metadata where supported, and
`release-evidence.json` marking completion of the preflight, not approval to deploy.

| Layout | APK | Metadata |
| --- | --- | --- |
| `bippic-phone` | `BipPic.apk` | `version.json`: versionName, versionCode, sha256 |
| `bippic-tv` | `BipPic-TV.apk` | No assumed server TV updater; evidence only |
| `bipplay-phone` | `phone.apk` | `phone.json`: version, build, sha256 |
| `bipplay-tv` | `tv.apk` | `tv.json`: version, build, sha256 |

The supplied commit and installed build are operator assertions, not cryptographic source provenance.
The evidence and metadata are not a signed update manifest. No automatic download, signature-key
rotation, cache deployment, service restart, compatibility claim or device installation is performed.
Public and private family package IDs and certificate pins must be kept separate.

## Release gate

- Test an in-place installation on the owner's designated phone/TV without deleting the existing
  installation or data; verify profile, settings, backup, playback and server compatibility.
- Record the actual candidate artifact SHA-256 and outcome. A signature alone cannot prove usability.
- Qualify the whole update set and publish under separate preview/stable channels. The future server
  updater must verify an authenticated release manifest, include compatibility checks, publish APK
  and metadata atomically, and retain the previous qualified package. Do not copy these two files
  independently into an active cache.

Run the tool's isolated unit tests with
`python3 -m unittest discover -s tests -p test_prepare_preview.py -v`.
Tests simulate Android SDK output; use real SDK verification and a designated device for acceptance.
