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
#     ./Scripts/release/build-signed-release.sh [--resume]
#
# One command leaves everything publish.sh needs: a preflight (identity, notary
# profile, Sparkle key, network) fails in seconds instead of after the build; then
# the build, notarization and verification; then the feed is rebuilt from the live
# appcast and the published DMGs, the appcast item and deltas are generated, published
# items are checked unchanged, and every delta is applied and compared byte-for-byte.
# Network steps retry. After any failure past signing, rerun with --resume: the
# signed app is reused and finished steps are skipped.
#
# Run it from Terminal: a sandboxed shell cannot read the login keychain, where the
# notary profile and the Sparkle key live.
#
# Optional overrides:
#   RASC_RELEASE_VERSION         (default: MARKETING_VERSION from Xcode project)
#   RASC_RELEASE_BUILD           (default: CURRENT_PROJECT_VERSION from Xcode project)
#   RASC_NOTARY_PROFILE          (default: RASC_NOTARY_KEYCHAIN_PROFILE or "RASC_NOTARY")
#   RASC_RELEASE_OUTPUT_DIR      (default: build/release/<version>)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
source "${ROOT}/common.sh"

RESUME=0
for argument in "$@"; do
  case "${argument}" in
    --resume) RESUME=1 ;;
    -h|--help) sed -n '2,30p' "$0" >&2; exit 0 ;;
    *) echo "error: unknown argument: ${argument}" >&2; exit 2 ;;
  esac
done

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

SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-rasc-sparkle}"
release_preflight "${SIGNING_IDENTITY}" "${NOTARY_PROFILE}" "${SPARKLE_ACCOUNT}"

RASC_RELEASE_RESUME="${RESUME}" "${ROOT}/build-updater-rc.sh"

echo "==> Running strict notarized release verification on Rasc.app and ${DMG_FILENAME}..."
"${ROOT}/verify-release.sh" "${OUT_DIR}/export/Rasc.app"
"${ROOT}/verify-release.sh" "${OUT_DIR}/${DMG_FILENAME}"

FEED_DIR="${BUILD_DIR}/updater-rc/feed"
if grep -q "<sparkle:version>${BUILD}</sparkle:version>" "${FEED_DIR}/appcast.xml" 2>/dev/null \
  && ls "${FEED_DIR}"/Rasc"${BUILD}"-*.delta >/dev/null 2>&1; then
  echo "==> The feed already has build ${BUILD}; verifying it again..."
  "${ROOT}/verify-deltas.sh" "${BUILD}" "${OUT_DIR}/${DMG_FILENAME}" "${FEED_DIR}"
else
  "${ROOT}/prepare-feed.sh" --feed-dir "${FEED_DIR}"
  "${ROOT}/generate-release-appcast.sh" \
    --version "${VERSION}" \
    --prefix "https://github.com/rafaeltorresng/rasc/releases/download/v${VERSION}/" \
    --dmg "${OUT_DIR}/${DMG_FILENAME}" \
    --account "${SPARKLE_ACCOUNT}" \
    --feed-dir "${FEED_DIR}"
fi
python3 - "${FEED_DIR}/appcast.xml" "${BUILD}" <<'PY'
import sys
import xml.etree.ElementTree as ET
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
for item in ET.parse(sys.argv[1]).getroot().findall("./channel/item"):
    if item.findtext(f"{{{SPARKLE}}}version") == sys.argv[2]:
        floor = item.findtext(f"{{{SPARKLE}}}minimumSystemVersion")
        if floor != "15.0":
            sys.exit(f"error: build {sys.argv[2]} has sparkle:minimumSystemVersion {floor}, expected 15.0")
        break
else:
    sys.exit(f"error: the appcast has no build {sys.argv[2]}")
PY

echo ""
echo "Notarized production release verified:"
echo "  App:      ${OUT_DIR}/export/Rasc.app"
echo "  DMG:      ${OUT_DIR}/${DMG_FILENAME}"
echo "  Checksum: ${OUT_DIR}/${DMG_FILENAME}.sha256"
echo "  Appcast:  ${FEED_DIR}/appcast.xml (deltas Rasc${BUILD}-*.delta)"
echo ""
echo "Next: commit the version bump, CHANGELOG and docs/RELEASE-NOTES-v${VERSION}.md on"
echo "release/v${VERSION}, then run: Scripts/release/publish.sh pr ${VERSION} ${BUILD}"
