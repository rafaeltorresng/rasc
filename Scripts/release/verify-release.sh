#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/common.sh"

require_command codesign
require_command spctl
require_command xcrun
require_command hdiutil
require_command ditto

ARTIFACT_PATH="${1:-${DMG_PATH}}"
TEMP_DIR=""
MOUNTED=false

cleanup() {
  if [[ "${MOUNTED}" == true ]]; then
    if hdiutil detach "${MOUNT_POINT}" >/dev/null; then
      MOUNTED=false
    else
      echo "warning: could not unmount ${MOUNT_POINT}; temporary directory retained" >&2
      return
    fi
  fi
  if [[ -n "${TEMP_DIR}" && -d "${TEMP_DIR}" ]]; then
    rm -rf "${TEMP_DIR}"
  fi
}
trap cleanup EXIT

if [[ ! -e "${ARTIFACT_PATH}" ]]; then
  echo "usage: $0 [path-to-dmg-or-app]" >&2
  echo "error: artifact not found at ${ARTIFACT_PATH}" >&2
  exit 1
fi

verify_app() {
  local app_path="$1"
  echo "==> codesign verify (deep, strict): ${app_path}"
  codesign --verify --deep --strict --verbose=2 "${app_path}"

  echo "==> codesign display"
  codesign --display --verbose=4 "${app_path}"

  local signature
  signature="$(codesign --display --verbose=4 "${app_path}" 2>&1)"
  if ! grep -q '^Authority=Developer ID Application:' <<<"${signature}" \
    || ! grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' <<<"${signature}" \
    || ! grep -Eq '^.*flags=.*runtime' <<<"${signature}" \
    || ! grep -q '^Timestamp=' <<<"${signature}"; then
    echo "error: a timestamped Developer ID signature, Team ID and hardened runtime are required" >&2
    exit 1
  fi

  local team_id
  team_id="$(sed -n 's/^TeamIdentifier=//p' <<<"${signature}" | head -n 1)"

  local xpc_rel xpc_path xpc_name xpc_sig
  for xpc_rel in "${VOICE_DOWNLOADER_XPC_REL}" "${VOICE_READER_XPC_REL}"; do
    xpc_path="${app_path}/${xpc_rel}"
    [[ -d "${xpc_path}" ]] || continue
    xpc_name="$(basename "${xpc_path}")"
    echo "==> Verifying ${xpc_name} signature and entitlements"
    codesign --verify --strict --verbose=2 "${xpc_path}"
    xpc_sig="$(codesign --display --verbose=4 "${xpc_path}" 2>&1)"
    if ! grep -q "^TeamIdentifier=${team_id}$" <<<"${xpc_sig}" \
      || ! grep -Eq '^.*flags=.*runtime' <<<"${xpc_sig}" \
      || ! grep -q '^Timestamp=' <<<"${xpc_sig}"; then
      echo "error: ${xpc_name} must be timestamped with TeamIdentifier=${team_id} and hardened runtime" >&2
      exit 1
    fi
    if [[ "${xpc_rel}" == "${VOICE_READER_XPC_REL}" ]]; then
      verify_voice_reader_entitlements "${xpc_path}"
    else
      verify_voice_downloader_entitlements "${xpc_path}"
    fi
  done

  local sparkle_path="${app_path}/Contents/Frameworks/Sparkle.framework"
  if [[ -d "${sparkle_path}" ]]; then
    echo "==> Verifying embedded Sparkle.framework"
    codesign --verify --deep --strict --verbose=2 "${sparkle_path}"
    local sparkle_bin
    for sparkle_bin in \
      "${sparkle_path}" \
      "${sparkle_path}/Versions/B/Autoupdate" \
      "${sparkle_path}/Versions/B/Updater.app" \
      "${sparkle_path}/Versions/B/XPCServices/Installer.xpc" \
      "${sparkle_path}/Versions/B/XPCServices/Downloader.xpc"; do
      local sparkle_sig
      sparkle_sig="$(codesign --display --verbose=4 "${sparkle_bin}" 2>&1)"
      if ! grep -q "^TeamIdentifier=${team_id}$" <<<"${sparkle_sig}" \
        || ! grep -q '^Timestamp=' <<<"${sparkle_sig}"; then
        echo "error: Sparkle component ${sparkle_bin} must match TeamIdentifier=${team_id} with secure timestamp" >&2
        exit 1
      fi
    done
    local sparkle_key
    sparkle_key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "${app_path}/Contents/Info.plist" 2>/dev/null || true)"
    if [[ -z "${sparkle_key}" || "${sparkle_key}" == "REPLACE_WITH_ED25519_PUBLIC_KEY" ]]; then
      echo "error: Sparkle release must inject a real SUPublicEDKey" >&2
      exit 1
    fi
  fi

  local frameworks_dir="${app_path}/Contents/Frameworks"
  if [[ -d "${frameworks_dir}" ]]; then
    while IFS= read -r -d '' dylib; do
      echo "==> Verifying embedded dylib $(basename "${dylib}")"
      codesign --verify --strict --verbose=2 "${dylib}"
      local dylib_sig
      dylib_sig="$(codesign --display --verbose=4 "${dylib}" 2>&1)"
      if ! grep -q "^TeamIdentifier=${team_id}$" <<<"${dylib_sig}" \
        || ! grep -Eq '^.*flags=.*runtime' <<<"${dylib_sig}" \
        || ! grep -q '^Timestamp=' <<<"${dylib_sig}"; then
        echo "error: embedded dylib $(basename "${dylib}") must carry TeamIdentifier=${team_id}, hardened runtime, and timestamp" >&2
        exit 1
      fi
    done < <(find "${frameworks_dir}" -maxdepth 1 -type f -name '*.dylib' -print0)
  fi

  local resources_dir="${app_path}/Contents/Resources"
  if [[ -d "${resources_dir}" ]]; then
    while IFS= read -r -d '' bundle; do
      if [[ -d "${bundle}/Contents/_CodeSignature" || -d "${bundle}/_CodeSignature" ]]; then
        echo "==> Verifying signed resource bundle $(basename "${bundle}")"
        codesign --verify --strict --verbose=2 "${bundle}"
        local bundle_sig
        bundle_sig="$(codesign --display --verbose=4 "${bundle}" 2>&1)"
        if ! grep -q "^TeamIdentifier=${team_id}$" <<<"${bundle_sig}" \
          || ! grep -q '^Timestamp=' <<<"${bundle_sig}"; then
          echo "error: signed resource bundle $(basename "${bundle}") must carry TeamIdentifier=${team_id} and timestamp" >&2
          exit 1
        fi
      fi
    done < <(find "${resources_dir}" -maxdepth 1 -type d -name '*.bundle' -print0)
  fi

  echo "==> entitlements"
  codesign --display --entitlements :- "${app_path}" | plutil -p -

  if grep -q 'get-task-allow' <<<"$(codesign --display --entitlements :- "${app_path}" 2>/dev/null)"; then
    echo "error: debug entitlement get-task-allow is present" >&2
    exit 1
  fi

  local entitlements
  entitlements="$(codesign --display --entitlements :- "${app_path}" 2>/dev/null)"
  if grep -Eq '"com.apple.security.app-sandbox" => (1|true)' <<<"$(plutil -p - <<<"${entitlements}")"; then
    echo "error: direct distribution must not enable App Sandbox" >&2
    exit 1
  fi
  if grep -q 'com.apple.security.network' <<<"${entitlements}"; then
    echo "error: unexpected network entitlements" >&2
    exit 1
  fi
  if grep -Eq '"com.apple.security.cs.disable-library-validation" => (1|true)' <<<"$(plutil -p - <<<"${entitlements}")"; then
    echo "error: Developer ID builds must rely on Apple Library Validation without disable-library-validation" >&2
    exit 1
  fi

  local expected_version="${RASC_EXPECTED_VERSION:-$(marketing_version_from_project)}"
  local expected_build="${RASC_EXPECTED_BUILD:-$(build_number_from_project)}"
  local info="${app_path}/Contents/Info.plist"
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${info}")" != "${BUNDLE_ID}" ]] \
    || [[ "$(marketing_version_from_app "${app_path}")" != "${expected_version}" ]] \
    || [[ "$(build_number_from_app "${app_path}")" != "${expected_build}" ]]; then
    echo "error: bundle identifier, version or build differs from expected (${BUNDLE_ID} ${expected_version} build ${expected_build})" >&2
    exit 1
  fi
  if [[ -n "$(find "${app_path}" \( -name '*.xctest' -o -name '*.sqlite' -o -name '*.sqlite-wal' -o -name 'RefinementEvals.v1.json' -o -name '*.debug.dylib' \) -print -quit)" ]]; then
    echo "error: development data or test/debug artifacts found in app bundle" >&2
    exit 1
  fi

  if grep -Eq '__LLVM_COV|__llvm_prf' <<<"$(xcrun size -m "${app_path}/Contents/MacOS/Rasc")"; then
    echo "error: test coverage data found in the executable; build with RELEASE_BUILD_SETTINGS" >&2
    exit 1
  fi

  echo "==> Platform floor"
  verify_platform_floor "${app_path}/Contents/MacOS/Rasc" || exit 1

  echo "==> Gatekeeper assessment"
  spctl --assess --type execute --verbose=4 "${app_path}"
}

if [[ "${ARTIFACT_PATH}" == *.dmg ]]; then
  TEMP_DIR="$(mktemp -d)"
  MOUNT_POINT="${TEMP_DIR}/mount"
  mkdir -p "${MOUNT_POINT}"
  hdiutil attach -nobrowse -readonly -mountpoint "${MOUNT_POINT}" "${ARTIFACT_PATH}" >/dev/null
  MOUNTED=true
  verify_app "${MOUNT_POINT}/Rasc.app"
  hdiutil detach "${MOUNT_POINT}" >/dev/null
  MOUNTED=false

  echo "==> stapler validate (DMG)"
  xcrun stapler validate "${ARTIFACT_PATH}"

  echo "==> codesign + Gatekeeper assessment (DMG container)"
  codesign --verify --strict --verbose=2 "${ARTIFACT_PATH}"
  spctl --assess --type open --context context:primary-signature --verbose=4 "${ARTIFACT_PATH}"
  spctl --assess --type install --verbose=4 "${ARTIFACT_PATH}"
elif [[ "${ARTIFACT_PATH}" == *.app ]]; then
  verify_app "${ARTIFACT_PATH}"

  echo "==> stapler validate (app)"
  xcrun stapler validate "${ARTIFACT_PATH}"
else
  echo "error: unsupported artifact type: ${ARTIFACT_PATH}" >&2
  exit 1
fi

echo "Verification passed for ${ARTIFACT_PATH}"
