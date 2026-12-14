#!/usr/bin/env bash
# Re-sign the release APK with all three signature schemes, and prove it.
#
# `flutter build apk --release` produces a v2+v3 APK whose v1 (JAR) signature is
# only a *stub*: because minSdk is 24, AGP decides JAR signing is unnecessary and
# writes a signature block whose only content is `X-Android-APK-Signed: 2, 3`.
# That is legal and most devices accept it, but some OEM package verifiers — the
# installer on a Realme/Narzo being one the owner has actually hit — show a bare
# "App not installed" for it, with no reason and no log line on the device.
# Signing explicitly with --min-sdk-version 21 forces a real JAR signature
# alongside v2 and v3, which costs nothing and removes the ambiguity.
#
# It also zipaligns first, because apksigner rewrites the archive and the order
# matters: align, then sign.
#
# Usage: tool/sign_release.sh [in.apk] [out.apk]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IN="${1:-$ROOT/build/app/outputs/flutter-apk/app-release.apk}"
OUT="${2:-$ROOT/dist/ledgercalc-release-signed.apk}"

BUILD_TOOLS="${ANDROID_HOME:-$HOME/android-sdk}/build-tools"
BT="$(ls -d "$BUILD_TOOLS"/* 2>/dev/null | sort -V | tail -1)"
[ -x "$BT/apksigner" ] || { echo "apksigner not found under $BUILD_TOOLS" >&2; exit 1; }

PROPS="$ROOT/android/key.properties"
[ -f "$PROPS" ] || { echo "missing $PROPS" >&2; exit 1; }
prop() { grep -E "^$1=" "$PROPS" | head -1 | cut -d= -f2-; }
# storeFile may be relative or absolute; make it absolute for apksigner.
KS="$(prop storeFile)"
case "$KS" in /*) ;; *) KS="$ROOT/$KS" ;; esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

"$BT/zipalign" -p -f 4 "$IN" "$TMP/aligned.apk"
"$BT/apksigner" sign \
  --ks "$KS" \
  --ks-key-alias "$(prop keyAlias)" \
  --ks-pass "pass:$(prop storePassword)" \
  --key-pass "pass:$(prop keyPassword)" \
  --min-sdk-version 21 \
  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true \
  --out "$OUT" "$TMP/aligned.apk"

echo "signed: $OUT"
"$BT/apksigner" verify --min-sdk-version 21 --verbose "$OUT" \
  | grep -E 'Verifies|Verified using'

# A stub v1 signature is the whole reason this script exists, so failing to
# produce a real one is an error, not a warning.
"$BT/apksigner" verify --min-sdk-version 21 --verbose "$OUT" \
  | grep -q 'Verified using v1 scheme (JAR signing): true' \
  || { echo "ERROR: v1 JAR signature is still a stub" >&2; exit 1; }
echo "v1 JAR signature: real"
