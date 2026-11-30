#!/usr/bin/env bash
# ==============================================================================
# 3X-UI Clean — Shared upstream checkout + patch entry point
#
# Usage: prepare-upstream.sh <upstream-ref> <dest-dir>
#
# Used verbatim by .github/workflows/build-clean.yml, the one reusable build
# shared by ci-verify-patch.yml and sync-and-release.yml, so compatibility
# verification and release builds patch exactly the same way (every
# architecture is then compiled from that single patched tree).
#
#   * Full-history clone (no --depth / --filter): git apply --3way always finds
#     its merge base. apply-clean.sh additionally self-heals shallow clones.
#   * Tags are verified to resolve to the commit they name, and internal/config/version
#     must match the tag (EXPECTED_UPSTREAM_TAG).
#   * CLEAN_TREE_OUT (optional) receives the patched git tree id so separate jobs
#     can prove they built byte-identical patched sources.
# ==============================================================================
set -Eeuo pipefail

REF="${1:?usage: prepare-upstream.sh <upstream-ref> <dest-dir>}"
DEST="${2:?usage: prepare-upstream.sh <upstream-ref> <dest-dir>}"
UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/MHSanaei/3x-ui.git}"
PATCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[[ ! -e "${DEST}" ]] || { echo "[PREPARE] Refusing to reuse existing ${DEST}" >&2; exit 1; }

echo "[PREPARE] Cloning ${UPSTREAM_URL} @ ${REF} (full history)..."
for attempt in 1 2 3; do
    if git -c advice.detachedHead=false clone --quiet --branch "${REF}" "${UPSTREAM_URL}" "${DEST}"; then
        break
    fi
    rm -rf -- "${DEST}"
    (( attempt == 3 )) && { echo "[PREPARE] git clone failed after 3 attempts" >&2; exit 1; }
    sleep $(( attempt * 5 ))
done

if [[ "${REF}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    tag_commit="$(git -C "${DEST}" rev-parse "refs/tags/${REF}^{commit}")"
    head_commit="$(git -C "${DEST}" rev-parse HEAD)"
    [[ "${tag_commit}" == "${head_commit}" ]] ||
        { echo "[PREPARE] HEAD ${head_commit} does not match tag ${REF} (${tag_commit})" >&2; exit 1; }
    export EXPECTED_UPSTREAM_TAG="${REF}"
fi

echo "[PREPARE] Upstream HEAD: $(git -C "${DEST}" rev-parse HEAD)"
bash "${PATCH_DIR}/apply-clean.sh" "${DEST}"
