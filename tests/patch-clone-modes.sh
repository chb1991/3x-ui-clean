#!/usr/bin/env bash
# Patch-application regression test across clone strategies.
#
# Usage: tests/patch-clone-modes.sh [upstream-tag]   (default: patches/PATCH_BASE)
#
# Proves that apply-clean.sh yields the SAME patched tree for a full clone, a
# shallow --depth=1 clone and a partial --filter=blob:none clone (the exact
# clone mode that broke "Verify Clean Patch Compatibility" #37), i.e. that
# git apply --3way never silently degrades to context-only application.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:-$(tr -d '[:space:]' < "${ROOT}/patches/PATCH_BASE")}"
URL="${UPSTREAM_URL:-https://github.com/MHSanaei/3x-ui.git}"
W="$(mktemp -d)"
trap 'rm -rf -- "${W}"' EXIT

declare -A TREES
for mode in full shallow partial; do
    case "${mode}" in
        full)    args=() ;;
        shallow) args=(--depth 1) ;;
        partial) args=(--filter=blob:none) ;;
    esac
    echo "=== ${mode} clone of ${TAG} ==="
    git -c advice.detachedHead=false clone --quiet "${args[@]}" --branch "${TAG}" "${URL}" "${W}/${mode}"
    CLEAN_TREE_OUT="${W}/${mode}.tree" EXPECTED_UPSTREAM_TAG="${TAG}" \
        bash "${ROOT}/patches/apply-clean.sh" "${W}/${mode}" > "${W}/${mode}.log" 2>&1 ||
        { cat "${W}/${mode}.log"; echo "FAIL: apply-clean.sh on ${mode} clone"; exit 1; }
    if grep -q 'Falling back to direct application' "${W}/${mode}.log"; then
        cat "${W}/${mode}.log"; echo "FAIL: git apply degraded to direct application on ${mode} clone"; exit 1
    fi
    TREES[${mode}]="$(cat "${W}/${mode}.tree")"
    echo "  patched tree: ${TREES[${mode}]}"
done

[[ "${TREES[full]}" == "${TREES[shallow]}" && "${TREES[full]}" == "${TREES[partial]}" ]] ||
    { echo "FAIL: patched trees differ between clone modes"; exit 1; }

# Re-running the patch on an already-patched tree must be refused, not double-applied.
if bash "${ROOT}/patches/apply-clean.sh" "${W}/full" > /dev/null 2>&1; then
    echo "FAIL: apply-clean.sh accepted an already-patched (non-pristine) tree"; exit 1
fi
echo "PASS: identical patched tree ${TREES[full]} for full/shallow/partial clones of ${TAG}"
