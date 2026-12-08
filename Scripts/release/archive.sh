#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/common.sh"

require_command xcodebuild
require_development_team

rm -rf "${ARCHIVE_PATH}"
mkdir -p "${BUILD_DIR}"

echo "Archiving ${SCHEME} (${CONFIGURATION})..."
xcodebuild \
  -project "${PROJECT_PATH}" \
  -scheme "${SCHEME}" \
  -configuration "${CONFIGURATION}" \
  -destination 'generic/platform=macOS' \
  -archivePath "${ARCHIVE_PATH}" \
  ${SHARED_SOURCE_PACKAGES_ARGS[@]+"${SHARED_SOURCE_PACKAGES_ARGS[@]}"} \
  archive \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  DEVELOPMENT_TEAM="${RASC_DEVELOPMENT_TEAM}" \
  CODE_SIGN_STYLE=Manual \
  "CODE_SIGN_IDENTITY=Developer ID Application" \
  "${RELEASE_BUILD_SETTINGS[@]}"

echo "Archive created at ${ARCHIVE_PATH}"
