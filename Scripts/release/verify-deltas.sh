#!/usr/bin/env bash
# Prove that every Sparkle delta of a release rebuilds the new app exactly: apply each
# Rasc<build>-<old>.delta to the old app from its DMG and compare every file and symlink
# with the app in the new DMG.
#
#   Scripts/release/verify-deltas.sh <build> <new.dmg> [feed-dir]
set -euo pipefail

source "$(dirname "$0")/common.sh"
require_command hdiutil
require_command ditto
require_command shasum
require_command python3

BUILD="${1:?usage: $0 <build> <new.dmg> [feed-dir]}"
NEW_DMG="${2:?usage: $0 <build> <new.dmg> [feed-dir]}"
FEED_DIR="${3:-${BUILD_DIR}/updater-rc/feed}"
BINARY_DELTA="${ROOT_DIR}/build/sparkle-tools/bin/BinaryDelta"
[[ -x "${BINARY_DELTA}" ]] || { echo "error: missing ${BINARY_DELTA}" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/rasc-deltas.XXXXXX")"
mounts=()
cleanup() {
  local mount
  for mount in ${mounts[@]+"${mounts[@]}"}; do hdiutil detach -quiet "${mount}" 2>/dev/null || true; done
  rm -rf "${work}"
}
trap cleanup EXIT

app_from_dmg() { # <dmg> <destination app>
  local mount="${work}/mount-$(basename "$2")"
  mkdir -p "${mount}"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "${mount}" "$1"
  mounts+=("${mount}")
  ditto "${mount}/Rasc.app" "$2"
  hdiutil detach -quiet "${mount}"
}

manifest() { # every file's sha256 and every symlink's target, relative to the bundle
  (cd "$1" && {
    find . -type f -exec shasum -a 256 {} +
    find . -type l -exec sh -c 'for link; do echo "link ${link} -> $(readlink "${link}")"; done' _ {} +
  } | LC_ALL=C sort)
}

# old build -> its DMG file name, from the appcast
python3 - "${FEED_DIR}/appcast.xml" > "${work}/dmgs" <<'PY'
import os, sys
import xml.etree.ElementTree as ET
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
for item in ET.parse(sys.argv[1]).getroot().findall("./channel/item"):
    enclosure = item.find("enclosure")
    if enclosure is not None:
        print(item.findtext(f"{{{SPARKLE}}}version"), os.path.basename(enclosure.get("url")))
PY

app_from_dmg "${NEW_DMG}" "${work}/new.app"
manifest "${work}/new.app" > "${work}/new.manifest"

failed=0
checked=0
for delta in "${FEED_DIR}"/Rasc"${BUILD}"-*.delta; do
  [[ -e "${delta}" ]] || { echo "error: no Rasc${BUILD}-*.delta in ${FEED_DIR}" >&2; exit 1; }
  old="$(basename "${delta}" .delta)"; old="${old#Rasc${BUILD}-}"
  dmg="$(awk -v build="${old}" '$1 == build { print $2 }' "${work}/dmgs")"
  if [[ -z "${dmg}" || ! -f "${FEED_DIR}/${dmg}" ]]; then
    echo "  $(basename "${delta}"): FAIL (old DMG for build ${old} is not in the feed)"
    failed=1; continue
  fi
  app_from_dmg "${FEED_DIR}/${dmg}" "${work}/old-${old}.app"
  if "${BINARY_DELTA}" apply "${work}/old-${old}.app" "${work}/out-${old}.app" "${delta}" >/dev/null 2>&1 \
    && manifest "${work}/out-${old}.app" | cmp -s - "${work}/new.manifest"; then
    echo "  $(basename "${delta}"): rebuilds build ${BUILD} byte-for-byte"
  else
    echo "  $(basename "${delta}"): FAIL"
    failed=1
  fi
  checked=$((checked + 1))
done

(( failed == 0 )) || { echo "error: delta verification failed" >&2; exit 1; }
echo "All ${checked} deltas for build ${BUILD} verified."
