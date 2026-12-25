# Signing the release APK

The release APK carries two signatures: a classical one for Android 16 and
lower, and an APK Signature Scheme **v3.2** hybrid block — one classical signer
plus one ML-DSA signer — for Android 17 and later. See
[APK signature scheme v3.2](https://source.android.com/docs/security/features/apksigning/v3-2).

## The keystore

`android/app/hktransports.p12`, named by `storeFile` in `android/key.properties`,
holds three private keys:

| Alias | Key | What it signs |
| --- | --- | --- |
| `rotation` | the app's existing signing key, re-bundled | the v2 and v3.0 blocks, and the root of both hybrid lineages |
| `classic` | new classical key (RSA 4096) | the classical half of the v3.2 block |
| `pqc` | new ML-DSA-65 key | the post-quantum half of the v3.2 block |

The two hybrid keys must be **new** material: the platform reads the hybrid
block as an implicit key rotation, so reusing the existing key in it is refused.
The existing key stays `rotation` and is what the lineage is rooted at, which is
also what lets an APK update the copy already installed.

`keyPassword` and `storePassword` apply to all three entries.

## What each build does

1. **Gradle** signs the APK with `rotation` alone. That is the classical block
   Android 16 and lower verify, and it is what `flutter build apk` produces.
2. **`buildRelease.sh`** signs it again with `apksigner`, this time with all
   three identities: `rotation` for the classical block, and `classic` + `pqc`
   for the v3.2 block, each of the hybrid signers carrying its own lineage out
   of `rotation`:

```sh
apksigner sign --ks hktransports.p12 --ks-key-alias rotation ... \
  --next-signer --ks hktransports.p12 --ks-key-alias classic \
    --signer-lineage signing/lineage-classic.bin --hybrid-signer-role classical \
  --next-signer --ks hktransports.p12 --ks-key-alias pqc \
    --signer-lineage signing/lineage-pqc.bin --hybrid-signer-role pqc \
  --hybrid-min-sdk-version 37 --out HKTransports-v<version>-<flavor>.apk app-<flavor>-release.apk
```

The two lineages hold the same preceding history — both start at `rotation` —
because the platform compares them before it trusts the pair. They live in
`android/app/signing/` and are generated from the keystore, so neither is
committed. `buildRelease.sh` creates them on first use and then checks the
capability the whole design depends on: both grant `ROLLBACK` to `rotation` while
`allowRollback` in `android/key.properties` is `true`, which is the default. A
lineage that lacks it — made by hand, or by an older copy of the script — is
widened in place with `apksigner lineage --set-rollback true` before anything is
signed, because the capability cannot be granted to an APK a device already has.

That capability is the classical fallback Android asks for during the first
hybrid rollout: *"the signing lineage for the hybrid block should grant the
`ROLLBACK` capability to K0. If deployment issues arise, this capability lets
the app fall back to a classical signature without disrupting user updates."* So
if a hybrid signing goes wrong, `app-<flavor>-release.apk` — the Gradle output,
already signed by `rotation` alone, no hybrid block and no lineage — still
installs over the phones that took a hybrid build.

Once the rollout is settled the platform recommends taking the capability off
again: set `allowRollback=false` in `android/key.properties`, then strip it from
both lineages with the key that holds it.

```sh
export HKTS_STORE_PASS=<storePassword> HKTS_KEY_PASS=<keyPassword>
for lineage in classic pqc; do
  apksigner lineage \
    --in android/app/signing/lineage-$lineage.bin \
    --out android/app/signing/lineage-$lineage.rollback \
    --signer --ks android/app/hktransports.p12 --ks-key-alias rotation \
    --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
    --set-rollback false
  mv android/app/signing/lineage-$lineage.rollback \
     android/app/signing/lineage-$lineage.bin
done
```

The script then runs `apksigner verify -v` and fails the build unless it reads
`Verified using v3.2 scheme (APK Signature Scheme v3.2): true`, so an APK that
lost its hybrid block cannot be installed by accident.

## What it needs

- **build-tools 37.0.0 or later**, named by `buildToolsVersion` in
  `android/key.properties`. Earlier releases have no `--hybrid-signer-role`,
  `--signer-lineage` or `--hybrid-min-sdk-version`.
- **JDK 24 or later** on `PATH`, for ML-DSA through the Java cryptography APIs.
  JDK 25 is what this machine builds with.
- `android/local.properties` keeps `sdk.dir`, which is where the script finds
  `apksigner`.

`--hybrid-min-sdk-version 37` targets Android 17, the first release with the
scheme. While API 37 is still a development release, `apksigner verify` shows
the block as `minSdkVersion=36 (dev release=true)`; it becomes plain `37` once
the stable platform ships, and the stripping-protection attributes it writes into
the v3.0 block are what stop a device from accepting an APK whose hybrid block
was removed.

## Verifying by hand

```sh
$ANDROID_HOME/build-tools/37.0.0/apksigner verify -v --print-certs \
  build/app/outputs/flutter-apk/HKTransports-v<version>-full.apk
```

expects `Verified using v2 scheme: true`, `v3 scheme: true`, `v3.2 scheme: true`,
a `V3.0 Signer` naming the rotation key, and a `V3.2 Hybrid Classical Signer`
next to a `V3.2 Hybrid PQC Signer` whose key algorithm reads `ML-DSA`.
