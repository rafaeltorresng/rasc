#!/usr/bin/env bash
# Publish a built, notarized Rasc release through a pull request.
#
#   Scripts/release/publish.sh pr      <version> <build>   # push release/v<version>, open the PR
#   Scripts/release/publish.sh release <version> <build>   # after the PR is merged: tag + GitHub Release
#
# Expects the artifacts that build-signed-release.sh leaves behind:
#   build/release/<version>/Rasc-<version>.dmg (+ .sha256)
#   build/updater-rc/feed/appcast.xml and Rasc<build>-*.delta
#   docs/releases/v<version>.md (GitHub Release body, no HTML comments)
# Never pushes to main and never merges: the maintainer merges the PR.
# The website (appcast, download facts) is published from rasc-web afterwards.
set -euo pipefail

source "$(dirname "$0")/common.sh"
require_command gh
require_command git
require_command shasum
require_command curl

STAGE="${1:-}"; VERSION="${2:-}"; BUILD="${3:-}"
if [[ ! "${STAGE}" =~ ^(pr|release)$ || ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "${BUILD}" =~ ^[0-9]+$ ]]; then
  echo "usage: $0 pr|release <version> <build>" >&2
  exit 64
fi

TAG="v${VERSION}"
BRANCH="release/${TAG}"
DMG="${BUILD_DIR}/release/${VERSION}/Rasc-${VERSION}.dmg"
FEED="${BUILD_DIR}/updater-rc/feed"
NOTES="${ROOT_DIR}/docs/releases/${TAG}.md"
REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"

cd "${ROOT_DIR}"

preflight() {
  [[ -z "$(git status --porcelain)" ]] || { echo "error: working tree is not clean" >&2; exit 1; }
  [[ -f "${DMG}" && -f "${DMG}.sha256" ]] || { echo "error: missing ${DMG} or its .sha256" >&2; exit 1; }
  (cd "$(dirname "${DMG}")" && shasum -a 256 -c "$(basename "${DMG}").sha256")
  python3 Scripts/check-rules.py --release
  [[ -f "${NOTES}" ]] || { echo "error: missing ${NOTES}" >&2; exit 1; }
  if grep -q '<!--' "${NOTES}"; then echo "error: ${NOTES} still has an HTML comment/placeholder" >&2; exit 1; fi
  grep -q "MARKETING_VERSION = ${VERSION};" Rasc.xcodeproj/project.pbxproj || { echo "error: MARKETING_VERSION is not ${VERSION}" >&2; exit 1; }
  grep -q "CURRENT_PROJECT_VERSION = ${BUILD};" Rasc.xcodeproj/project.pbxproj || { echo "error: CURRENT_PROJECT_VERSION is not ${BUILD}" >&2; exit 1; }
  grep -q "<sparkle:version>${BUILD}</sparkle:version>" "${FEED}/appcast.xml" || { echo "error: ${FEED}/appcast.xml has no build ${BUILD} item" >&2; exit 1; }
  bash "${ROOT_DIR}/Scripts/release/verify-release.sh" "${DMG}"
}

case "${STAGE}" in
  pr)
    preflight
    [[ "$(git branch --show-current)" == "${BRANCH}" ]] || { echo "error: run from ${BRANCH}" >&2; exit 1; }
    git fetch origin
    git merge-base --is-ancestor origin/main HEAD || { echo "error: rebase ${BRANCH} on origin/main first" >&2; exit 1; }
    git push -u origin "${BRANCH}"
    if [[ "$(gh pr view "${BRANCH}" --json state --jq .state 2>/dev/null)" == "OPEN" ]]; then
      echo "PR already open: $(gh pr view "${BRANCH}" --json url --jq .url)"
    else
      gh pr create --base main --head "${BRANCH}" \
        --title "chore(release): prepare Rasc ${VERSION} (build ${BUILD})" \
        --body-file "${NOTES}"
    fi
    echo "Next: review and merge the PR, then run: $0 release ${VERSION} ${BUILD}"
    ;;

  release)
    git fetch origin --tags
    state="$(gh pr view "${BRANCH}" --json state --jq .state)"
    [[ "${state}" == "MERGED" ]] || { echo "error: PR for ${BRANCH} is ${state}, not MERGED" >&2; exit 1; }
    git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null && { echo "error: tag ${TAG} already exists" >&2; exit 1; }
    git switch main
    git merge --ff-only origin/main
    preflight
    git tag -a "${TAG}" -m "Rasc ${VERSION} (build ${BUILD})"
    git push origin "${TAG}"
    deltas=("${FEED}"/Rasc"${BUILD}"-*.delta)
    gh release create "${TAG}" --verify-tag --title "Rasc ${VERSION} (build ${BUILD})" \
      --notes-file "${NOTES}" "${DMG}" "${DMG}.sha256" "${deltas[@]}"
    expected="$(cut -d' ' -f1 "${DMG}.sha256")"
    public="$(retry curl -fsSL "https://github.com/${REPO}/releases/download/${TAG}/$(basename "${DMG}")" | shasum -a 256 | cut -d' ' -f1)"
    [[ "${public}" == "${expected}" ]] || { echo "error: public DMG sha256 ${public} != ${expected}" >&2; exit 1; }
    for delta in "${deltas[@]}"; do
      local_sha="$(shasum -a 256 "${delta}" | cut -d' ' -f1)"
      public_sha="$(retry curl -fsSL "https://github.com/${REPO}/releases/download/${TAG}/$(basename "${delta}")" | shasum -a 256 | cut -d' ' -f1)"
      [[ "${public_sha}" == "${local_sha}" ]] || { echo "error: public $(basename "${delta}") differs from the local file" >&2; exit 1; }
    done
    echo "Published ${TAG}; public DMG and ${#deltas[@]} deltas verified byte-for-byte."
    echo "Next: copy ${FEED}/appcast.xml to rasc-web/public/appcast.xml, update src/content/facts.ts,"
    echo "index.html, infra/download-tracker/wrangler.toml and the Releases page through a rasc-web PR,"
    echo "then run rasc-web scripts/deploy-site.sh --worker."
    ;;
esac
