#!/usr/bin/env bash
# Native AppKit suites. The test host uses its own bundle id so it can launch
# while the shipping app is open, and Debug builds refuse the personal database.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${DERIVED_DATA_PATH:-/tmp/rasc-native-tests}"
PERSONAL_DATABASES=(
  "$HOME/Library/Application Support/Rasc/Rasc.sqlite"
  "$HOME/Library/Containers/com.rafaeltorres.rasc/Data/Library/Application Support/Rasc/Rasc.sqlite"
  "$HOME/Library/Application Support/Rasc/Direct/Rasc.sqlite"
  "$HOME/Library/Application Support/Rasc/Development/Rasc.sqlite"
)

cleanup() {
  if [[ -z "${DERIVED_DATA_PATH:-}" && "${KEEP_DERIVED_DATA:-0}" != "1" ]]; then
    rm -rf "$DERIVED"
  fi
}
trap cleanup EXIT

stamp() {
  stat -f '%m %z' "$1" 2>/dev/null || echo "missing"
}

before_stamps=()
for database in "${PERSONAL_DATABASES[@]}"; do
  before_stamps+=("$(stamp "$database")")
done

PACKAGE_ARGS=()
if [[ -d "$ROOT/.derivedData/Rasc/SourcePackages/checkouts" ]]; then
  PACKAGE_ARGS=(
    -clonedSourcePackagesDirPath "$ROOT/.derivedData/Rasc/SourcePackages"
    -disableAutomaticPackageResolution
  )
fi

if swift -e 'import Quartz; let d = CGSessionCopyCurrentDictionary() as? [String: Any]; print(d?["CGSSessionScreenIsLocked"] as? Int ?? 0)' 2>/dev/null | grep -qx '1'; then
  echo "note: macOS screen is locked (CGSSessionScreenIsLocked=1); live WindowServer key-window and occlusion tests require an unlocked session or CI." >&2
fi

xcodebuild test \
  -project "$ROOT/Rasc.xcodeproj" \
  -scheme Rasc \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" \
  "${PACKAGE_ARGS[@]}" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  RASC_APP_BUNDLE_IDENTIFIER=com.rafaeltorres.rasc.testhost \
  -only-testing:RascTests/PanelControllerTests \
  -only-testing:RascTests/HomeWindowControllerTests \
  -only-testing:RascTests/SettingsWindowPresentationTests \
  -only-testing:RascTests/WindowFrameStoreTests \
  -only-testing:RascTests/AppReliabilityLifecycleTests \
  -only-testing:RascTests/DisplayCoordinateTests \
  -only-testing:RascTests/ScratchpadPanelLevelPolicyTests \
  -only-testing:RascTests/SettingsWindowFitTests \
  -only-testing:RascTests/ShortcutKeycapTokenTests \
  -only-testing:RascTests/InternalShortcutStoreTests \
  -only-testing:RascTests/NaturalListEditingTests \
  -only-testing:RascTests/VisualTokenContrastTests \
  -only-testing:RascTests/TransientPanelSizingTests \
  -only-testing:RascTests/ScratchpadEditorCaretTests \
  -only-testing:RascTests/OnboardingBehaviorTests \
  -only-testing:RascTests/HomeSessionTests

changed=0
for index in "${!PERSONAL_DATABASES[@]}"; do
  database="${PERSONAL_DATABASES[$index]}"
  after="$(stamp "$database")"
  if [[ "${before_stamps[$index]}" != "$after" ]]; then
    echo "error: personal Rasc database changed during native tests: $database" >&2
    echo "  ${before_stamps[$index]} -> $after" >&2
    changed=1
  fi
done
if [[ "$changed" -ne 0 ]]; then
  exit 1
fi

echo "Personal databases unchanged."
