#!/usr/bin/env bash
set -euo pipefail

VERSION_LINE="$(awk '$1 == "version:" { print $2; exit }' pubspec.yaml)"
if [[ -z "${VERSION_LINE}" ]]; then
  echo "Unable to read version from pubspec.yaml" >&2
  exit 1
fi

APP_VERSION="${VERSION_LINE%%+*}"
APP_BUILD="${VERSION_LINE#*+}"
if [[ "${APP_BUILD}" == "${VERSION_LINE}" ]]; then
  APP_BUILD=0
fi

FLAVOR="${1:-full}"
case "${FLAVOR}" in
  full|foss|gplay) ;;
  *)
    echo "Unknown flavor: ${FLAVOR} (expected full, foss, or gplay)" >&2
    exit 1
    ;;
esac

DART_DEFINES=(
  --dart-define=APP_VERSION="${APP_VERSION}"
  --dart-define=APP_BUILD="${APP_BUILD}"
  --dart-define=APP_FLAVOR="${FLAVOR}"
)

# Extra defines for a one-off build, space separated: a staging appconfig url,
# for instance, without changing the default the release is built with.
if [[ -n "${EXTRA_DART_DEFINES:-}" ]]; then
  # shellcheck disable=SC2206 # the value is a list of defines on purpose
  EXTRA=(${EXTRA_DART_DEFINES})
  DART_DEFINES+=("${EXTRA[@]}")
fi

if [[ "${FLAVOR}" != "foss" ]]; then
  KMB_ETA_SECRET_FILE="${KMB_ETA_SECRET_FILE:-secrets/kmb_eta.json}"
  if [[ ! -f "${KMB_ETA_SECRET_FILE}" ]]; then
    echo "Missing local KMB ETA secret file: ${KMB_ETA_SECRET_FILE}" >&2
    exit 1
  fi
  DART_DEFINES+=(--dart-define-from-file="${KMB_ETA_SECRET_FILE}")
fi

KEY_PROPERTIES=android/key.properties
if [[ ! -f "${KEY_PROPERTIES}" ]]; then
  echo "Missing ${KEY_PROPERTIES}: the release keystore and its aliases live there." >&2
  exit 1
fi

# One value from key.properties, empty when the key is absent.
property() {
  sed -n "s/^$1=//p" "${KEY_PROPERTIES}" | tail -1
}

STORE_FILE="android/app/$(property storeFile)"
if [[ ! -f "${STORE_FILE}" ]]; then
  echo "Missing signing keystore: ${STORE_FILE}" >&2
  echo "It must hold the aliases $(property rotationAlias), $(property classicAlias) and $(property pqcAlias); see docs/apk_signing.md." >&2
  exit 1
fi

flutter build apk --release --obfuscate \
  --flavor "${FLAVOR}" \
  --split-debug-info=./debug-info \
  "${DART_DEFINES[@]}"

SOURCE_APK="build/app/outputs/flutter-apk/app-${FLAVOR}-release.apk"
OUTPUT_APK="build/app/outputs/flutter-apk/HKTransports-v${APP_VERSION}-${FLAVOR}.apk"

# APK Signature Scheme v3.2: a second, hybrid signature pass.
#
# Gradle signs the APK with the rotation key alone, which is the classical block
# Android 16 and lower verify and the root of the app's rotation lineage. The
# hybrid block is a signature scheme the Android Gradle Plugin has no setting
# for, so it is applied here with apksigner: `classic` and `pqc` sign the v3.2
# block, each with its own lineage out of the rotation key, and apksigner writes
# the stripping-protection attributes into the v3.0 block that say the hybrid
# block must be there. Android 17 verifies both signers and the shared lineage;
# everything older ignores the block and keeps the v3.0 signature.
SDK_DIR="$(sed -n 's/^sdk\.dir=//p' android/local.properties | tail -1)"
BUILD_TOOLS="$(property buildToolsVersion)"
APKSIGNER="${SDK_DIR}/build-tools/${BUILD_TOOLS}/apksigner"
if [[ ! -x "${APKSIGNER}" ]]; then
  echo "Missing apksigner: ${APKSIGNER}" >&2
  echo "Set buildToolsVersion in ${KEY_PROPERTIES} to a build-tools release that supports v3.2 (37.0.0 or later)." >&2
  exit 1
fi

STORE_PASSWORD="$(property storePassword)"
KEY_PASSWORD="$(property keyPassword)"
ROTATION_ALIAS="$(property rotationAlias)"
CLASSIC_ALIAS="$(property classicAlias)"
PQC_ALIAS="$(property pqcAlias)"
HYBRID_MIN_SDK="$(property hybridMinSdkVersion)"
LINEAGE_CLASSIC="android/app/$(property lineageClassic)"
LINEAGE_PQC="android/app/$(property lineagePqc)"
ALLOW_ROLLBACK="$(property allowRollback)"
ALLOW_ROLLBACK="${ALLOW_ROLLBACK:-true}"

mkdir -p "$(dirname "${LINEAGE_CLASSIC}")" "$(dirname "${LINEAGE_PQC}")"

# One lineage per hybrid signer, both rooted at the rotation key and carrying the
# same history, which is what the platform checks before it trusts the pair.
#
# Both grant ROLLBACK to the rotation key while `allowRollback` is true, which is
# what Android asks for during the first hybrid rollout: a build signed by the
# rotation key alone — the Gradle output, no hybrid block at all — must still
# install over a device that already took a hybrid build, so a hybrid signature
# that turns out wrong can be undone without stranding anyone. It is a capability
# of that key recorded in the lineage, not a signing flag: once the deployment is
# settled, `allowRollback=false` stops granting it and the commands in
# docs/apk_signing.md take it off the lineages.
make_lineage() {
  local output="$1" new_alias="$2"
  if [[ -f "${output}" ]]; then
    return
  fi
  "${APKSIGNER}" rotate \
    --out "${output}" \
    --old-signer --ks "${STORE_FILE}" --ks-key-alias "${ROTATION_ALIAS}" \
    --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
    --set-rollback "${ALLOW_ROLLBACK}" \
    --new-signer --ks "${STORE_FILE}" --ks-key-alias "${new_alias}" \
    --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS
}

# The first entry of a lineage is the rotation key, so the first capability line
# is the one that lets it sign again.
rollback_capability() {
  "${APKSIGNER}" lineage --in "$1" --print-certs 2>/dev/null |
    sed -n 's/^Has rollback capability[[:space:]]*:[[:space:]]*//p' | head -1
}

# A lineage on disk may predate the capability or have been made without it, and
# a device that installed a hybrid build cannot be rescued by a later signing
# mistake, so the capability is put back before anything is signed. Rewriting the
# lineage keeps the certificate history; it is only safe while no APK signed with
# that lineage has shipped, because the platform reads the capability from the
# copy embedded in the installed APK.
ensure_rollback() {
  local lineage_file="$1" widened="${1}.rollback"
  if [[ "${ALLOW_ROLLBACK}" != "true" ]]; then
    return
  fi
  if [[ "$(rollback_capability "${lineage_file}")" == "true" ]]; then
    return
  fi
  "${APKSIGNER}" lineage --in "${lineage_file}" --out "${widened}" \
    --signer --ks "${STORE_FILE}" --ks-key-alias "${ROTATION_ALIAS}" \
    --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
    --set-rollback true
  mv "${widened}" "${lineage_file}"
  if [[ "$(rollback_capability "${lineage_file}")" != "true" ]]; then
    echo "Lineage ${lineage_file} does not grant rollback to ${ROTATION_ALIAS}." >&2
    echo "A build signed by that key alone could not replace a hybrid one." >&2
    exit 1
  fi
}

export HKTS_STORE_PASS="${STORE_PASSWORD}"
export HKTS_KEY_PASS="${KEY_PASSWORD}"

make_lineage "${LINEAGE_CLASSIC}" "${CLASSIC_ALIAS}"
make_lineage "${LINEAGE_PQC}" "${PQC_ALIAS}"
ensure_rollback "${LINEAGE_CLASSIC}"
ensure_rollback "${LINEAGE_PQC}"

"${APKSIGNER}" sign \
  --v1-signing-enabled false \
  --v2-signing-enabled true \
  --v3-signing-enabled true \
  --v4-signing-enabled false \
  --ks "${STORE_FILE}" --ks-key-alias "${ROTATION_ALIAS}" \
  --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
  --next-signer \
  --ks "${STORE_FILE}" --ks-key-alias "${CLASSIC_ALIAS}" \
  --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
  --signer-lineage "${LINEAGE_CLASSIC}" \
  --hybrid-signer-role classical \
  --next-signer \
  --ks "${STORE_FILE}" --ks-key-alias "${PQC_ALIAS}" \
  --ks-pass env:HKTS_STORE_PASS --key-pass env:HKTS_KEY_PASS \
  --signer-lineage "${LINEAGE_PQC}" \
  --hybrid-signer-role pqc \
  --hybrid-min-sdk-version "${HYBRID_MIN_SDK}" \
  --out "${OUTPUT_APK}" \
  "${SOURCE_APK}"

VERIFY="$("${APKSIGNER}" verify -v --print-certs "${OUTPUT_APK}" 2>&1)"
if ! grep -q 'Verified using v3.2 scheme (APK Signature Scheme v3.2): true' <<<"${VERIFY}"; then
  echo "The hybrid signature did not verify:" >&2
  echo "${VERIFY}" >&2
  exit 1
fi

echo "APK: ${OUTPUT_APK}"
