#!/usr/bin/env bash
# Produce a Developer ID-signed, Apple-notarized, Sparkle-enabled release DMG.
#
# Prerequisites:
#   - A "Developer ID Application" certificate in the login keychain
#   - A notarytool keychain profile (e.g. xcrun notarytool store-credentials "RASC_NOTARY")
#   - Sparkle Ed25519 keypair in the login keychain under SPARKLE_ACCOUNT (default: rasc-sparkle)
#
# Usage:
#   RASC_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#     ./Scripts/release/build-signed-release.sh
#
# Optional overrides:
#   RASC_RELEASE_VERSION         (default: MARKETING_VERSION from Xcode project)
#   RASC_RELEASE_BUILD           (default: CURRENT_PROJECT_VERSION from Xcode project)
#   RASC_NOTARY_PROFILE          (default: RASC_NOTARY_KEYCHAIN_PROFILE or "RASC_NOTARY")
#   RASC_RELEASE_OUTPUT_DIR      (default: build/release/<version>)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
source "${ROOT}/common.sh"

SIGNING_IDENTITY="${RASC_SIGNING_IDENTITY:-}"
if [[ -z "${SIGNING_IDENTITY}" || "${SIGNING_IDENTITY}" == "-" ]]; then
  if command -v security >/dev/null 2>&1; then
    AUTO_ID="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)"
    SIGNING_IDENTITY="${AUTO_ID}"
  fi
fi

if [[ -z "${SIGNING_IDENTITY}" || "${SIGNING_IDENTITY}" == "-" ]]; then
  cat >&2 <<'EOF'
error: no Developer ID Application signing identity found or specified.

Install your "Developer ID Application" certificate in your login keychain or export:

  export RASC_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)"
EOF
  exit 1
fi

VERSION="${RASC_RELEASE_VERSION:-$(marketing_version_from_project)}"
BUILD="${RASC_RELEASE_BUILD:-$(build_number_from_project)}"
NOTARY_PROFILE="${RASC_NOTARY_PROFILE:-${RASC_NOTARY_KEYCHAIN_PROFILE:-RASC_NOTARY}}"
OUT_DIR="${RASC_RELEASE_OUTPUT_DIR:-${BUILD_DIR}/release/${VERSION}}"
DMG_FILENAME="Rasc-${VERSION}.dmg"

export RASC_RC_VERSION="${VERSION}"
export RASC_RC_BUILD="${BUILD}"
export RASC_RC_OUTPUT_DIR="${OUT_DIR}"
export RASC_DMG_FILENAME="${DMG_FILENAME}"
export RASC_SIGNING_IDENTITY="${SIGNING_IDENTITY}"
export RASC_NOTARY_PROFILE="${NOTARY_PROFILE}"
export RASC_EXPECTED_VERSION="${VERSION}"
export RASC_EXPECTED_BUILD="${BUILD}"

"${ROOT}/build-updater-rc.sh"

echo "==> Running strict notarized release verification on Rasc.app and ${DMG_FILENAME}..."
"${ROOT}/verify-release.sh" "${OUT_DIR}/export/Rasc.app"
"${ROOT}/verify-release.sh" "${OUT_DIR}/${DMG_FILENAME}"

echo ""
echo "Notarized production release verified:"
echo "  App:      ${OUT_DIR}/export/Rasc.app"
echo "  DMG:      ${OUT_DIR}/${DMG_FILENAME}"
echo "  Checksum: ${OUT_DIR}/${DMG_FILENAME}.sha256"
