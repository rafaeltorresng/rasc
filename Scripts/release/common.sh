#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/Rasc.xcodeproj"
SCHEME="Rasc"
CONFIGURATION="Release"
BUILD_DIR="${ROOT_DIR}/build"
ARCHIVE_PATH="${BUILD_DIR}/Rasc.xcarchive"
EXPORT_DIR="${BUILD_DIR}/export"
APP_PATH="${EXPORT_DIR}/Rasc.app"
DMG_PATH="${BUILD_DIR}/Rasc.dmg"
STAGING_DIR="${BUILD_DIR}/dmg-staging"

BUNDLE_ID="com.rafaeltorres.rasc"
ENTITLEMENTS_PATH="${ROOT_DIR}/Rasc/Rasc.entitlements"
VOICE_DOWNLOADER_ENTITLEMENTS="${ROOT_DIR}/VoiceModelDownloader/VoiceModelDownloader.entitlements"
VOICE_DOWNLOADER_XPC_REL="Contents/XPCServices/com.rafaeltorres.rasc.VoiceModelDownloader.xpc"
VOICE_READER_ENTITLEMENTS="${ROOT_DIR}/VoiceLanguageReader/VoiceLanguageReader.entitlements"
VOICE_READER_XPC_REL="Contents/XPCServices/com.rafaeltorres.rasc.VoiceLanguageReader.xpc"
SHARED_SOURCE_PACKAGES_DIR="${ROOT_DIR}/.derivedData/Rasc/SourcePackages"

SHARED_SOURCE_PACKAGES_ARGS=()
if [[ -d "${SHARED_SOURCE_PACKAGES_DIR}" ]]; then
  SHARED_SOURCE_PACKAGES_ARGS=(
    -clonedSourcePackagesDirPath "${SHARED_SOURCE_PACKAGES_DIR}"
    -disableAutomaticPackageResolution
  )
fi

# Command-line build settings apply to Swift package targets too (project
# settings do not), so every shipping xcodebuild call optimizes for size.
# Measured: -14.7% executable; FTS5 search ~+2%, ASR inference unchanged.
# The shared scheme gathers test coverage, which otherwise leaves about 3.5 MB of
# counters in the shipped executable. Both settings are needed to keep it out.
RELEASE_BUILD_SETTINGS=(
  SWIFT_OPTIMIZATION_LEVEL=-Osize
  ENABLE_CODE_COVERAGE=NO
  CLANG_COVERAGE_MAPPING=NO
)

BETA_DIR="${BUILD_DIR}/private-beta"
BETA_DERIVED_DATA="${BETA_DIR}/DerivedData"
BETA_EXPORT_DIR="${BETA_DIR}/export"
BETA_APP_PATH="${BETA_EXPORT_DIR}/Rasc.app"
BETA_STAGING_DIR="${BETA_DIR}/dmg-staging"
BETA_PRODUCTS_DIR="${BETA_DERIVED_DATA}/Build/Products/${CONFIGURATION}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command not found: $1" >&2
    exit 1
  fi
}

require_development_team() {
  if [[ -z "${RASC_DEVELOPMENT_TEAM:-}" ]]; then
    cat >&2 <<'EOF'
error: RASC_DEVELOPMENT_TEAM is not set.

Export your 10-character Apple Developer Team ID before archiving or exporting:

  export RASC_DEVELOPMENT_TEAM="YOURTEAMID"

EOF
    exit 1
  fi
}

marketing_version() {
  /usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' \
    "${ARCHIVE_PATH}/Info.plist"
}

build_number() {
  /usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' \
    "${ARCHIVE_PATH}/Info.plist"
}

marketing_version_from_project() {
  xcodebuild -showBuildSettings \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    2>/dev/null | awk -F' = ' '/^[[:space:]]*MARKETING_VERSION[[:space:]]*=/ {print $2; exit}'
}

build_number_from_project() {
  xcodebuild -showBuildSettings \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    2>/dev/null | awk -F' = ' '/^[[:space:]]*CURRENT_PROJECT_VERSION[[:space:]]*=/ {print $2; exit}'
}

marketing_version_from_app() {
  local app_path="$1"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "${app_path}/Contents/Info.plist"
}

build_number_from_app() {
  local app_path="$1"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
    "${app_path}/Contents/Info.plist"
}

beta_dmg_path() {
  local version="$1"
  echo "${BETA_DIR}/Rasc-${version}.dmg"
}

beta_checksum_path() {
  local dmg_path="$1"
  echo "${dmg_path}.sha256"
}

package_dmg() {
  local app_path="$1"
  local dmg_path="$2"
  local staging_dir="$3"

  require_command hdiutil
  require_command ditto

  if [[ -e "${dmg_path}" ]]; then
    echo "error: refusing to overwrite retained artifact ${dmg_path}. Move it to a versioned archive first." >&2
    exit 1
  fi
  rm -rf "${staging_dir}"
  mkdir -p "${staging_dir}"

  ditto "${app_path}" "${staging_dir}/Rasc.app"
  ln -s /Applications "${staging_dir}/Applications"

  # The install window, drawn by dmg/make-window.sh. Finder reads it from these
  # two files; the paths inside them expect the volume to be called "Rasc".
  mkdir "${staging_dir}/.background"
  cp "${ROOT_DIR}/Scripts/release/dmg/background.tiff" "${staging_dir}/.background/background.tiff"
  cp "${ROOT_DIR}/Scripts/release/dmg/DS_Store" "${staging_dir}/.DS_Store"

  # The disk wears the app's icon. The flag that says so lives on the volume
  # itself and -srcfolder drops it, so it is set on a writable image first.
  cp "${app_path}/Contents/Resources/AppIcon.icns" "${staging_dir}/.VolumeIcon.icns"
  local work_dir
  work_dir="$(mktemp -d)"
  hdiutil create -quiet -volname "Rasc" -srcfolder "${staging_dir}" -format UDRW "${work_dir}/rw.dmg"
  hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "${work_dir}/volume" "${work_dir}/rw.dmg"
  xattr -wx com.apple.FinderInfo \
    "0000000000000000040000000000000000000000000000000000000000000000" "${work_dir}/volume"
  hdiutil detach -quiet "${work_dir}/volume" ||
    { sleep 5; hdiutil detach -quiet -force "${work_dir}/volume"; }

  # ULMO (LZMA) needs macOS 10.15+, below the macOS 15 deployment target, and
  # is about a third smaller than UDZO for the same bundle.
  echo "Creating DMG at ${dmg_path}..."
  hdiutil convert "${work_dir}/rw.dmg" -format ULMO -o "${dmg_path}"
  rm -rf "${work_dir}"

  echo "DMG created at ${dmg_path}"
}

write_sha256_checksum() {
  local artifact_path="$1"
  local checksum_path="$2"

  require_command shasum

  (
    cd "$(dirname "${artifact_path}")"
    shasum -a 256 "$(basename "${artifact_path}")" > "$(basename "${checksum_path}")"
  )

  echo "SHA-256 checksum written to ${checksum_path}"
}

# Run a command up to RASC_RETRY_ATTEMPTS times (default 4), waiting 15 s, 30 s, 60 s
# between attempts. For network-bound steps that are safe to repeat: Apple's timestamp
# server (codesign --timestamp), notarytool, and Swift package resolution.
retry() {
  local attempts="${RASC_RETRY_ATTEMPTS:-4}" delay=15 attempt=1
  while true; do
    if "$@"; then return 0; fi
    if (( attempt >= attempts )); then
      echo "error: failed after ${attempts} attempts: $*" >&2
      return 1
    fi
    echo "warning: attempt ${attempt}/${attempts} failed; retrying in ${delay}s: $1 ${2:-}" >&2
    sleep "${delay}"
    attempt=$((attempt + 1)); delay=$((delay * 2))
  done
}

codesign_with_identity() {
  local identity="$1"
  shift
  if [[ "${identity}" == "-" ]]; then
    codesign --force --sign - --options runtime "$@"
  else
    # --timestamp reaches Apple's timestamp server, which fails transiently.
    retry codesign --force --sign "${identity}" --options runtime --timestamp "$@"
  fi
}

# Fail in seconds, not after a long build, when a Developer ID release cannot finish:
# the signing identity, the notarytool profile, the Sparkle key and Apple's services
# must all be reachable from this shell. A sandboxed shell (some agent or CI
# sandboxes) cannot read the login keychain: run the release from a normal Terminal.
release_preflight() {
  local identity="$1" notary_profile="$2" sparkle_account="$3"
  local failed=0
  echo "==> Preflight: signing identity, notary profile, Sparkle key, network"
  if [[ "$(security find-identity -v -p codesigning 2>/dev/null)" != *"\"${identity}\""* ]]; then
    echo "error: signing identity not found in the keychain: ${identity}" >&2
    failed=1
  fi
  if [[ -n "${notary_profile}" ]] && ! xcrun notarytool history --keychain-profile "${notary_profile}" >/dev/null 2>&1; then
    echo "error: notarytool keychain profile '${notary_profile}' is not readable from this shell." >&2
    echo "       Create it once with: xcrun notarytool store-credentials \"${notary_profile}\"" >&2
    echo "       If it exists, this shell cannot read the login keychain (sandbox): use Terminal." >&2
    failed=1
  fi
  local gen="${ROOT_DIR}/build/sparkle-tools/bin/generate_keys"
  if [[ ! -x "${gen}" ]]; then
    echo "error: Sparkle tools missing at ${gen} (see Vendor/Sparkle/README.md)" >&2
    failed=1
  elif ! "${gen}" -p --account "${sparkle_account}" >/dev/null 2>&1; then
    echo "error: Sparkle key '${sparkle_account}' is not readable from the login keychain" >&2
    failed=1
  fi
  local host
  for host in http://timestamp.apple.com/ts01 https://appstoreconnect.apple.com https://github.com; do
    if ! curl -sS -o /dev/null --max-time 20 "${host}"; then
      echo "error: cannot reach ${host}" >&2
      failed=1
    fi
  done
  (( failed == 0 )) || { echo "error: preflight failed; nothing was built." >&2; exit 1; }
}

verify_voice_downloader_entitlements() {
  local xpc_path="$1"
  local ent_out
  ent_out="$(codesign -d --entitlements :- "${xpc_path}" 2>/dev/null)"
  if ! grep -q 'com.apple.security.network.client' <<< "${ent_out}"; then
    echo "error: VoiceModelDownloader.xpc must carry com.apple.security.network.client" >&2
    exit 1
  fi
  if grep -q 'com.apple.security.device.audio-input' <<< "${ent_out}"; then
    echo "error: VoiceModelDownloader.xpc must not carry com.apple.security.device.audio-input" >&2
    exit 1
  fi
  if grep -q 'com.apple.security.files.user-selected.read-write' <<< "${ent_out}"; then
    echo "error: VoiceModelDownloader.xpc must not carry com.apple.security.files.user-selected.read-write" >&2
    exit 1
  fi
}

sign_voice_downloader_xpc() {
  local app_path="$1"
  local identity="${2:--}"
  local xpc_path="${app_path}/${VOICE_DOWNLOADER_XPC_REL}"
  if [[ ! -d "${xpc_path}" ]]; then
    return 0
  fi
  if [[ ! -f "${VOICE_DOWNLOADER_ENTITLEMENTS}" ]]; then
    echo "error: VoiceModelDownloader entitlements not found at ${VOICE_DOWNLOADER_ENTITLEMENTS}" >&2
    exit 1
  fi
  echo "==> Signing VoiceModelDownloader.xpc inside-out..."
  codesign_with_identity "${identity}" \
    --entitlements "${VOICE_DOWNLOADER_ENTITLEMENTS}" \
    "${xpc_path}"
  verify_voice_downloader_entitlements "${xpc_path}"
}

# It hears recordings, so it must not reach the network, the microphone or a file of the person's.
verify_voice_reader_entitlements() {
  local ent_out
  ent_out="$(codesign -d --entitlements :- "$1" 2>/dev/null)"
  if ! grep -q 'com.apple.security.app-sandbox' <<< "${ent_out}" \
    || grep -Eq 'com.apple.security.(network|device|files)' <<< "${ent_out}"; then
    echo "error: VoiceLanguageReader.xpc must be sandboxed, with nothing else" >&2
    exit 1
  fi
}

sign_voice_reader_xpc() {
  local xpc_path="$1/${VOICE_READER_XPC_REL}"
  [[ -d "${xpc_path}" ]] || return 0
  echo "==> Signing VoiceLanguageReader.xpc inside-out..."
  codesign_with_identity "${2:--}" --entitlements "${VOICE_READER_ENTITLEMENTS}" "${xpc_path}"
  verify_voice_reader_entitlements "${xpc_path}"
}

# Removes Mach-O slices outside the shipped architectures from every file under
# a directory. Run before signing: thinning invalidates existing signatures.
thin_macho_to_archs() {
  local root="$1"
  local archs="$2"
  [[ -d "${root}" ]] || return 0
  require_command lipo
  while IFS= read -r -d '' file; do
    local available
    available="$(lipo -archs "${file}" 2>/dev/null)" || continue
    local keep=()
    local arch
    for arch in ${archs}; do
      if [[ " ${available} " == *" ${arch} "* ]]; then
        keep+=("${arch}")
      fi
    done
    if [[ ${#keep[@]} -eq 0 ]]; then
      echo "error: ${file} has archs '${available}', none matching shipped archs '${archs}'" >&2
      exit 1
    fi
    if [[ "${keep[*]}" == "${available}" ]]; then
      continue
    fi
    local lipo_args=()
    if [[ ${#keep[@]} -eq 1 ]]; then
      lipo_args=(-thin "${keep[0]}")
    else
      for arch in "${keep[@]}"; do
        lipo_args+=(-extract "${arch}")
      done
    fi
    echo "==> Thinning $(basename "${file}") (${available} -> ${keep[*]})..."
    lipo "${file}" "${lipo_args[@]}" -output "${file}.thin"
    chmod "$(stat -f '%Lp' "${file}")" "${file}.thin"
    mv -f "${file}.thin" "${file}"
  done < <(find "${root}" -type f -print0)
}

sign_loose_framework_dylibs() {
  local app_path="$1"
  local identity="${2:--}"
  local frameworks_dir="${app_path}/Contents/Frameworks"
  if [[ ! -d "${frameworks_dir}" ]]; then
    return 0
  fi
  while IFS= read -r -d '' dylib; do
    echo "==> Signing embedded dylib $(basename "${dylib}")..."
    codesign_with_identity "${identity}" \
      --preserve-metadata=identifier \
      "${dylib}"
  done < <(find "${frameworks_dir}" -maxdepth 1 -type f -name '*.dylib' -print0)
}

sign_resource_bundles() {
  local app_path="$1"
  local identity="${2:--}"
  local resources_dir="${app_path}/Contents/Resources"
  if [[ ! -d "${resources_dir}" ]]; then
    return 0
  fi
  while IFS= read -r -d '' bundle; do
    if [[ -d "${bundle}/Contents/_CodeSignature" || -d "${bundle}/_CodeSignature" ]]; then
      echo "==> Signing resource bundle $(basename "${bundle}")..."
      codesign_with_identity "${identity}" \
        --preserve-metadata=identifier \
        "${bundle}"
    fi
  done < <(find "${resources_dir}" -maxdepth 1 -type d -name '*.bundle' -print0)
}

sign_app_inside_out() {
  local app_path="$1"
  local app_entitlements="$2"
  local identity="${3:--}"
  local llc_plist="${4:-}"

  sign_voice_downloader_xpc "${app_path}" "${identity}"
  sign_voice_reader_xpc "${app_path}" "${identity}"
  sign_loose_framework_dylibs "${app_path}" "${identity}"
  sign_resource_bundles "${app_path}" "${identity}"

  local sign_args=(--entitlements "${app_entitlements}")
  if [[ -n "${llc_plist}" ]]; then
    sign_args+=(--library-constraint "${llc_plist}")
  fi
  codesign_with_identity "${identity}" "${sign_args[@]}" "${app_path}"
  codesign --verify --deep --strict --verbose=2 "${app_path}"

  local xpc_path="${app_path}/${VOICE_DOWNLOADER_XPC_REL}"
  if [[ -d "${xpc_path}" ]]; then
    verify_voice_downloader_entitlements "${xpc_path}"
  fi
  if [[ -d "${app_path}/${VOICE_READER_XPC_REL}" ]]; then
    verify_voice_reader_entitlements "${app_path}/${VOICE_READER_XPC_REL}"
  fi
}

# The app must open on macOS 15, where FoundationModels does not exist: weak-linked, minos 15.0, in every architecture.
verify_platform_floor() {
  local executable="$1" loads minos
  local framework="/System/Library/Frameworks/FoundationModels.framework"
  loads="$(otool -l "${executable}" | awk -v fm="${framework}" '
    /^Load command/ { cmd = "" }
    $1 == "cmd" { cmd = $2 }
    $1 == "name" && index($2, fm) == 1 { print cmd }' | sort -u)"
  if [[ "${loads}" != "LC_LOAD_WEAK_DYLIB" ]]; then
    echo "error: FoundationModels must be weak-linked in ${executable} (found: ${loads:-no link}); the app would not open on macOS 15" >&2
    return 1
  fi
  minos="$(vtool -show-build "${executable}" | awk '$1 == "minos" { print $2 }' | sort -u)"
  if [[ "${minos}" != "15.0" ]]; then
    echo "error: ${executable} needs macOS '${minos:-unknown}', expected 15.0" >&2
    return 1
  fi
  echo "FoundationModels weak-linked; minos ${minos}"
}
