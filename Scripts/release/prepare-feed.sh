#!/usr/bin/env bash
# Prepare build/updater-rc/feed for a new release from what is already published, so a
# release can be cut from any clone: the live appcast is the source of truth, and the
# previous DMGs that Sparkle needs to compute deltas come from their GitHub Release URLs.
#
#   Scripts/release/prepare-feed.sh [--feed-dir DIR] [--count N] [--appcast-url URL]
#
#   --feed-dir     default build/updater-rc/feed
#   --count        previous releases to fetch for deltas (default 6, matching
#                  generate-release-appcast.sh --maximum-deltas)
#   --appcast-url  default https://rasc.app/appcast.xml
#
# Each downloaded DMG must match the length in the appcast and, when GitHub has one, its
# .sha256 sidecar; Ed25519 signatures are checked later by verify-appcast.py. A local
# appcast.xml that differs from the live one is kept aside, never silently lost.
set -euo pipefail

source "$(dirname "$0")/common.sh"
require_command curl
require_command shasum
require_command python3

FEED_DIR="${BUILD_DIR}/updater-rc/feed"
COUNT=6
APPCAST_URL="https://rasc.app/appcast.xml"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --feed-dir) FEED_DIR="${2:?missing value}"; shift 2 ;;
    --count) COUNT="${2:?missing value}"; shift 2 ;;
    --appcast-url) APPCAST_URL="${2:?missing value}"; shift 2 ;;
    -h|--help) sed -n '2,17p' "$0" >&2; exit 0 ;;
    *) echo "error: unknown argument: $1" >&2; exit 2 ;;
  esac
done
mkdir -p "${FEED_DIR}"

live="$(mktemp "${TMPDIR:-/tmp}/rasc-live-appcast.XXXXXX")"
trap 'rm -f "${live}"' EXIT
echo "==> Fetching the live appcast: ${APPCAST_URL}"
retry curl -fsSL --max-time 60 "${APPCAST_URL}?prepare=$(date +%s)" -o "${live}"
python3 -c 'import sys, xml.etree.ElementTree as ET; ET.parse(sys.argv[1])' "${live}"

if [[ -f "${FEED_DIR}/appcast.xml" ]] && ! cmp -s "${live}" "${FEED_DIR}/appcast.xml"; then
  kept="${FEED_DIR}/appcast.local-$(date +%Y%m%d%H%M%S).xml"
  mv "${FEED_DIR}/appcast.xml" "${kept}"
  echo "==> Local appcast.xml differed from the live feed; kept it as $(basename "${kept}")"
fi
cp "${live}" "${FEED_DIR}/appcast.xml"

# url<TAB>length of the newest COUNT full-release enclosures (not deltas).
python3 - "${live}" "${COUNT}" > "${FEED_DIR}/.prepare-list" <<'PY'
import sys
import xml.etree.ElementTree as ET
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
root = ET.parse(sys.argv[1]).getroot()
items = root.findall("./channel/item")
items.sort(key=lambda item: int(item.findtext(f"{{{SPARKLE}}}version") or 0), reverse=True)
for item in items[: int(sys.argv[2])]:
    enclosure = item.find("enclosure")
    if enclosure is not None:
        print(f"{enclosure.get('url')}\t{enclosure.get('length')}")
PY

while IFS=$'\t' read -r url length; do
  name="$(basename "${url}")"
  dest="${FEED_DIR}/${name}"
  if [[ -f "${dest}" && "$(stat -f %z "${dest}")" == "${length}" ]]; then
    echo "    ${name}: present"
    continue
  fi
  echo "==> Downloading ${name}"
  retry curl -fsSL --max-time 900 "${url}" -o "${dest}.part"
  [[ "$(stat -f %z "${dest}.part")" == "${length}" ]] || {
    echo "error: ${name} is $(stat -f %z "${dest}.part") B, the appcast says ${length} B" >&2
    exit 1
  }
  if sidecar="$(curl -fsSL --max-time 60 "${url}.sha256" 2>/dev/null)"; then
    expected="$(cut -d' ' -f1 <<< "${sidecar}")"
    actual="$(shasum -a 256 "${dest}.part" | cut -d' ' -f1)"
    [[ "${expected}" == "${actual}" ]] || { echo "error: ${name} sha256 ${actual} != ${expected}" >&2; exit 1; }
    echo "    sha256 matches the published sidecar"
  fi
  mv "${dest}.part" "${dest}"
done < "${FEED_DIR}/.prepare-list"
rm -f "${FEED_DIR}/.prepare-list"

echo "==> Feed ready in ${FEED_DIR} (live appcast + previous ${COUNT} DMGs)"
