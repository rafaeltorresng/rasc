#!/usr/bin/env bash
# Redraws the install window: background.tiff and DS_Store, both committed.
# Only needed when the design changes; releases copy the two files as they are.
# Needs Google Chrome and Python 3. The Python packages go to a temporary folder.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --hide-scrollbars \
  --user-data-dir="${WORK}/chrome" --allow-file-access-from-files --virtual-time-budget=2000 \
  --force-device-scale-factor=2 --window-size=660,500 \
  --screenshot="${WORK}/window.png" "file://${HERE}/window.html" 2>/dev/null

python3 -m venv "${WORK}/venv"
"${WORK}/venv/bin/pip" install --quiet ds_store==1.3.1 mac_alias==2.2.2 pillow
"${WORK}/venv/bin/python" "${HERE}/window.py" "${WORK}/window.png" "${HERE}" "${WORK}"
ls -l "${HERE}/background.tiff" "${HERE}/DS_Store"
