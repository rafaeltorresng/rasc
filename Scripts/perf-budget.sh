#!/usr/bin/env bash
# Local launch budget for a clean Debug Rasc. Does not change the app.
#
# The self-hosted runner labeled [self-hosted, macOS, rasc] is the maintainer's
# to install. This repository does not register one. A local run of this script
# is the check. The GitHub Actions workflow only dispatches onto that runner;
# it does not use GitHub-hosted macOS, because Actions has no credits.
# The runner needs a logged-in Aqua session so the menu-bar app can start.
#
# Debug Rasc has no storage-path setting. HOME is ignored: FileManager's
# application-support directory follows CFFIXED_USER_HOME. This script points
# that at an empty temporary directory and launches the Debug app, which stores
# notes under Development/, not Direct/. The measured process is also seatbelted
# so it cannot read or write ~/Library/Application Support/Rasc (including
# Direct/ and Development/), cannot read this app's preferences plist (including
# ByHost), and cannot write the rest of ~/Library/Preferences. cfprefsd is
# blocked. A clean
# container has no saved onboarding flag, so the first-run window may be up.
# That is the launch this budget measures.
#
# Limits: launch wall time 3 seconds, phys_footprint 40 MB (1024*1024).
# Launch time stops when the empty Development database exists. Memory is
# phys_footprint 1.5s after that. Numbers are printed either way.
# If any Rasc is already running, the script exits and does not kill it.
#
# Usage: Scripts/perf-budget.sh <derived-data-path>
set -euo pipefail
export LC_ALL=C

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCH_LIMIT_S="3"
MEMORY_LIMIT_BYTES=$((40 * 1024 * 1024))
GIVE_UP_S="15"
SETTLE_S="1.5"

if [[ $# -ne 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  echo "Usage: Scripts/perf-budget.sh <derived-data-path>" >&2
  exit 2
fi

DERIVED="$1"
if [[ "$DERIVED" != /* ]]; then
  DERIVED="$(pwd)/$DERIVED"
fi

REAL_HOME="$(python3 -c 'import os, pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')"
REAL_HOME_PHYS="$(cd "$REAL_HOME" && pwd -P)"
case "$REAL_HOME$REAL_HOME_PHYS" in
  *\"*|*\)*|*\(*|*\\*)
    echo "error: refusing to build a sandbox profile for this home path" >&2
    exit 1
    ;;
esac

PERSONAL_PATHS=(
  "$REAL_HOME/Library/Application Support/Rasc"
  "$REAL_HOME/Library/Application Support/Rasc/Direct"
  "$REAL_HOME/Library/Application Support/Rasc/Direct/Rasc.sqlite"
  "$REAL_HOME/Library/Application Support/Rasc/Direct/Rasc.sqlite-wal"
  "$REAL_HOME/Library/Application Support/Rasc/Direct/Rasc.sqlite-shm"
  "$REAL_HOME/Library/Application Support/Rasc/Development"
  "$REAL_HOME/Library/Application Support/Rasc/Development/Rasc.sqlite"
  "$REAL_HOME/Library/Application Support/Rasc/Development/Rasc.sqlite-wal"
  "$REAL_HOME/Library/Application Support/Rasc/Development/Rasc.sqlite-shm"
  "$REAL_HOME/Library/Application Support/Rasc/Rasc.sqlite"
  "$REAL_HOME/Library/Containers/com.rafaeltorres.rasc/Data/Library/Application Support/Rasc/Rasc.sqlite"
  "$REAL_HOME/Library/Preferences/com.rafaeltorres.rasc.plist"
)
if [[ "$REAL_HOME_PHYS" != "$REAL_HOME" ]]; then
  PERSONAL_PATHS+=(
    "$REAL_HOME_PHYS/Library/Application Support/Rasc/Direct/Rasc.sqlite"
    "$REAL_HOME_PHYS/Library/Application Support/Rasc/Development/Rasc.sqlite"
  )
fi

stamp_of() {
  if [[ -e "$1" ]]; then
    stat -f '%Fm %z' "$1"
  else
    echo missing
  fi
}

running_rasc_pids() {
  # Exact process name. A command line that merely mentions Rasc.app does not match.
  pgrep -x Rasc || true
}

refuse_if_rasc_is_running() {
  local pids
  pids="$(running_rasc_pids)"
  if [[ -n "$pids" ]]; then
    echo "Rasc is already running (pid $(echo "$pids" | tr '\n' ' ' | sed 's/ *$//')). Quit it, then run this script again. This check does not quit Rasc for you." >&2
    exit 1
  fi
}

measured_pid=""
binary=""
container=""
profile=""
before_stamps=()

process_is_measured_rasc() {
  local pid="$1"
  local command
  command="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  [[ -n "$binary" && "$command" == "$binary"* ]]
}

cleanup() {
  local pid="$measured_pid"
  local dir="$container"
  local sb="$profile"
  measured_pid=""
  container=""
  profile=""
  if [[ -n "$pid" ]] && process_is_measured_rasc "$pid"; then
    local child
    for child in $(pgrep -P "$pid" || true); do
      kill "$child" 2>/dev/null || true
    done
    kill "$pid" 2>/dev/null || true
    local _i
    for _i in 1 2 3 4 5 6 7 8 9 10; do
      process_is_measured_rasc "$pid" || break
      sleep 0.2
    done
    if process_is_measured_rasc "$pid"; then
      kill -9 "$pid" 2>/dev/null || true
    fi
  fi
  if [[ -n "$dir" ]]; then
    rm -rf "$dir"
  fi
  if [[ -n "$sb" ]]; then
    rm -f "$sb"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

now_s() {
  perl -MTime::HiRes=time -e 'printf "%.6f\n", time'
}

personal_changed() {
  local index now
  for index in "${!PERSONAL_PATHS[@]}"; do
    now="$(stamp_of "${PERSONAL_PATHS[$index]}")"
    if [[ "$now" != "${before_stamps[$index]}" ]]; then
      echo "error: personal Rasc data changed: ${PERSONAL_PATHS[$index]}" >&2
      echo "  ${before_stamps[$index]} -> $now" >&2
      return 0
    fi
  done
  return 1
}

ensure_debug_app() {
  local app="$DERIVED/Build/Products/Debug/Rasc.app"
  if [[ -d "$app" ]]; then
    printf '%s\n' "$app"
    return
  fi
  local package_args=()
  if [[ -d "$ROOT/.derivedData/Rasc/SourcePackages/checkouts" ]]; then
    package_args=(
      -clonedSourcePackagesDirPath "$ROOT/.derivedData/Rasc/SourcePackages"
      -disableAutomaticPackageResolution
    )
  fi
  # stdout is captured by the caller; keep the build log on the terminal.
  xcodebuild \
    -project "$ROOT/Rasc.xcodeproj" \
    -scheme Rasc \
    -configuration Debug \
    -derivedDataPath "$DERIVED" \
    "${package_args[@]}" \
    CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM= \
    build >&2
  if [[ ! -d "$app" ]]; then
    echo "error: Debug Rasc.app was not produced at $app" >&2
    exit 1
  fi
  printf '%s\n' "$app"
}

read_phys_footprint() {
  local pid="$1"
  footprint -p "$pid" --noCategories -f bytes 2>/dev/null | awk '
    $1 == "phys_footprint:" { print $2; exit }
  '
}

refuse_if_rasc_is_running

app="$(ensure_debug_app)"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
if [[ "$bundle_id" != "com.rafaeltorres.rasc" ]]; then
  echo "error: refusing to launch $app (bundle id $bundle_id)" >&2
  exit 1
fi
binary="$app/Contents/MacOS/Rasc"
if [[ ! -x "$binary" ]]; then
  echo "error: missing Debug executable $binary" >&2
  exit 1
fi

refuse_if_rasc_is_running

for path in "${PERSONAL_PATHS[@]}"; do
  before_stamps+=("$(stamp_of "$path")")
done

container="$(mktemp -d "${TMPDIR:-/tmp}/rasc-perf-budget.XXXXXX")"
case "$container" in
  "$REAL_HOME/Library/Application Support/Rasc"*|"$REAL_HOME_PHYS/Library/Application Support/Rasc"*)
    echo "error: temporary container resolved inside personal Rasc storage" >&2
    exit 1
    ;;
esac

profile="$(mktemp "${TMPDIR:-/tmp}/rasc-perf-budget.XXXXXX.sb")"
homes=("$REAL_HOME")
if [[ "$REAL_HOME_PHYS" != "$REAL_HOME" ]]; then
  homes+=("$REAL_HOME_PHYS")
fi
{
  echo '(version 1)'
  echo '(allow default)'
  echo '(deny mach-lookup'
  echo '    (global-name "com.apple.cfprefsd.agent")'
  echo '    (global-name "com.apple.cfprefsd.daemon"))'
  echo '(deny file-write*'
  for home in "${homes[@]}"; do
    echo "    (subpath \"$home/Library/Application Support/Rasc\")"
    echo "    (subpath \"$home/Library/Preferences\")"
    echo "    (subpath \"$home/Library/Caches/com.rafaeltorres.rasc\")"
    echo "    (subpath \"$home/Library/Saved Application State/com.rafaeltorres.rasc.savedState\")"
    echo "    (subpath \"$home/Library/Containers/com.rafaeltorres.rasc\")"
    echo "    (subpath \"$home/Library/HTTPStorages/com.rafaeltorres.rasc\")"
  done
  echo ')'
  # Reads of the personal store and this app's preferences stay closed.
  # The rest of Preferences stays readable so launch can see the global domain.
  echo '(deny file-read*'
  for home in "${homes[@]}"; do
    home_re="$(printf '%s' "$home" | sed -e 's/[.[\*^$()+?{|]/\\&/g')"
    echo "    (subpath \"$home/Library/Application Support/Rasc\")"
    echo "    (literal \"$home/Library/Preferences/com.rafaeltorres.rasc.plist\")"
    echo "    (regex #\"^${home_re}/Library/Preferences/ByHost/com\\.rafaeltorres\\.rasc\\.\")"
  done
  echo ')'
} >"$profile"

db="$container/Library/Application Support/Rasc/Development/Rasc.sqlite"
log="$container/launch.log"

# Record this pid and signal only it. Never use killall.
sandbox-exec -f "$profile" \
  /usr/bin/env \
  CFFIXED_USER_HOME="$container" \
  HOME="$container" \
  "$binary" >"$log" 2>&1 &
measured_pid=$!

start="$(now_s)"
launch_s=""
saw_database=0
while true; do
  elapsed="$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time - '"$start")"
  if [[ -f "$db" ]]; then
    launch_s="$elapsed"
    saw_database=1
    break
  fi
  if ! kill -0 "$measured_pid" 2>/dev/null; then
    launch_s="$elapsed"
    break
  fi
  if personal_changed; then
    launch_s="$elapsed"
    echo "launch_s=$launch_s" 
    echo "memory_mb=unavailable"
    echo "result=fail"
    exit 1
  fi
  if awk -v elapsed="$elapsed" -v limit="$GIVE_UP_S" 'BEGIN { exit !(elapsed >= limit) }'; then
    launch_s="$elapsed"
    break
  fi
  sleep 0.05
done

if [[ "$saw_database" -eq 1 ]] && kill -0 "$measured_pid" 2>/dev/null; then
  settle_start="$(now_s)"
  while true; do
    if ! kill -0 "$measured_pid" 2>/dev/null; then
      break
    fi
    if personal_changed; then
      echo "launch_s=$launch_s"
      echo "memory_mb=unavailable"
      echo "result=fail"
      exit 1
    fi
    settled="$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time - '"$settle_start")"
    if awk -v settled="$settled" -v limit="$SETTLE_S" 'BEGIN { exit !(settled >= limit) }'; then
      break
    fi
    sleep 0.05
  done
fi

memory_bytes=""
if kill -0 "$measured_pid" 2>/dev/null; then
  if lsof -nP -p "$measured_pid" 2>/dev/null | grep -F "$REAL_HOME/Library/Application Support/Rasc" >/dev/null; then
    echo "error: measured Rasc has the personal Application Support folder open" >&2
    echo "launch_s=$launch_s"
    echo "memory_mb=unavailable"
    echo "result=fail"
    exit 1
  fi
  memory_bytes="$(read_phys_footprint "$measured_pid" || true)"
fi

if personal_changed; then
  echo "launch_s=${launch_s:-unavailable}"
  echo "memory_mb=unavailable"
  echo "result=fail"
  exit 1
fi

if [[ -n "$memory_bytes" ]]; then
  memory_mb="$(awk -v bytes="$memory_bytes" 'BEGIN { printf "%.2f", bytes / 1048576 }')"
else
  memory_mb="unavailable"
fi

echo "launch_s=${launch_s:-unavailable}"
echo "memory_mb=$memory_mb"

failed=0
if [[ "$saw_database" -ne 1 ]]; then
  echo "error: Debug Rasc did not open an empty Development database in the temporary container" >&2
  failed=1
fi
if [[ -z "$launch_s" ]] || awk -v value="$launch_s" -v limit="$LAUNCH_LIMIT_S" 'BEGIN { exit !(value > limit) }'; then
  echo "error: launch ${launch_s:-unavailable}s exceeds ${LAUNCH_LIMIT_S}s" >&2
  failed=1
fi
if [[ -z "$memory_bytes" ]]; then
  echo "error: could not read phys_footprint" >&2
  failed=1
elif [[ "$memory_bytes" -gt "$MEMORY_LIMIT_BYTES" ]]; then
  echo "error: memory ${memory_mb} MB exceeds $((MEMORY_LIMIT_BYTES / 1048576)) MB phys_footprint" >&2
  failed=1
fi

if [[ "$failed" -ne 0 ]]; then
  echo "result=fail"
  if [[ -s "$log" ]]; then
    echo "launch log:" >&2
    tail -n 40 "$log" >&2 || true
  fi
  exit 1
fi

echo "result=pass"
