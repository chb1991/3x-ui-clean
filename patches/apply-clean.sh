#!/usr/bin/env bash
# ==============================================================================
# 3X-UI Clean — Deterministic De-Ad & Self-Update Takeover Patch Script
# Repository: https://github.com/chb1991/3x-ui-clean
# License: GPL-3.0
#
# Usage: apply-clean.sh <upstream-git-checkout>
#
# Environment:
#   CLEAN_REPO             owner/repo used for panel & CLI self-update (default chb1991/3x-ui-clean)
#   EXPECTED_UPSTREAM_TAG  if set (e.g. v3.13.0), refuse to patch any other upstream version
#   CLEAN_TREE_OUT         if set, write the git tree id of the patched source to this file
#   PATCH_DIAG_OUT         if set, write a Markdown conflict/failure report on error
#
# This script is the ONLY place the clean transformation is defined. Release
# builds and compatibility verification both reach it via prepare-upstream.sh.
# ==============================================================================
set -Eeuo pipefail

UPSTREAM_DIR="${1:-.}"
CLEAN_REPO="${CLEAN_REPO:-chb1991/3x-ui-clean}"
PATCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CALLSITES_PATCH="${PATCH_DIR}/callsites.patch"
REMOVE_LIST="${PATCH_DIR}/remove-files.txt"
PATCH_BASE="$(tr -d '[:space:]' < "${PATCH_DIR}/PATCH_BASE")"
UPSTREAM_COMMIT="unknown"
UPSTREAM_VER="unknown"

log_info()  { printf '\033[0;32m[CLEAN-PATCH]\033[0m %s\n' "$*"; }
log_warn()  { printf '\033[0;33m[CLEAN-WARN]\033[0m  %s\n' "$*" >&2; }
log_error() { printf '\033[0;31m[CLEAN-ERROR]\033[0m %s\n' "$*" >&2; }

write_diag() {
    local summary="$1" details="${2:-}" conflicts="${3:-}"
    [[ -n "${PATCH_DIAG_OUT:-}" ]] || return 0
    mkdir -p "$(dirname "${PATCH_DIAG_OUT}")"
    {
        echo "- **Upstream Version**: \`${EXPECTED_UPSTREAM_TAG:-v${UPSTREAM_VER}}\`"
        echo "- **Upstream Commit**: \`${UPSTREAM_COMMIT}\`"
        echo "- **Current Patch Base (\`patches/PATCH_BASE\`)**: \`${PATCH_BASE}\`"
        echo "- **Failure Summary**: ${summary}"
        if [[ -n "${conflicts}" ]]; then
            echo ""
            echo "### Conflicting Files"
            while IFS= read -r cf; do
                [[ -n "${cf}" ]] && echo "- \`${cf}\`"
            done <<< "${conflicts}"
        fi
        if [[ -n "${details}" ]]; then
            echo ""
            echo "### Error Log"
            echo '```text'
            printf '%s\n' "${details}" | head -n 250
            echo '```'
        fi
    } > "${PATCH_DIAG_OUT}"
}

die() {
    log_error "$1"
    write_diag "$1" "${2:-}" "${3:-}"
    exit 1
}

[[ "${CLEAN_REPO}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "Invalid CLEAN_REPO '${CLEAN_REPO}'."
[[ -n "${PATCH_BASE}" ]] || die "patches/PATCH_BASE is empty."
[[ -d "${UPSTREAM_DIR}/.git" && -f "${UPSTREAM_DIR}/go.mod" ]] ||
    die "Target directory '${UPSTREAM_DIR}' is not a 3x-ui git checkout (need .git and go.mod)."

cd "${UPSTREAM_DIR}"
git diff --quiet && git diff --cached --quiet ||
    die "Upstream checkout is not pristine; refusing to patch a modified tree."

UPSTREAM_COMMIT="$(git rev-parse HEAD)"
UPSTREAM_VER="$(tr -d '[:space:]' < internal/config/version)"
log_info "Applying 3X-UI Clean transformations to upstream v${UPSTREAM_VER} (${UPSTREAM_COMMIT::12}); patch base ${PATCH_BASE}."

if [[ -n "${EXPECTED_UPSTREAM_TAG:-}" ]]; then
    [[ "v${UPSTREAM_VER}" == "${EXPECTED_UPSTREAM_TAG}" ]] ||
        die "Upstream internal/config/version is v${UPSTREAM_VER}, expected ${EXPECTED_UPSTREAM_TAG}."
fi

# ------------------------------------------------------------------------------
# Step 0: Guarantee every preimage blob of callsites.patch is present locally.
#
# git apply --3way needs the exact blobs recorded in the patch "index" lines.
# Shallow (--depth) and partial (--filter=blob:none) clones of a newer upstream
# tag do not contain them, and git then silently "falls back to direct
# application", which fails as soon as upstream context moves. Instead of
# depending on how the caller cloned, fetch the patch base tag explicitly and
# fail hard if the blobs are still unreachable.
# ------------------------------------------------------------------------------
log_info "Step 0/4: Verifying 3-way merge base objects for ${PATCH_BASE}..."
mapfile -t PREIMAGE_BLOBS < <(sed -n -E 's/^index ([0-9a-f]{7,64})\.\.[0-9a-f]+( [0-7]+)?$/\1/p' "${CALLSITES_PATCH}" | sort -u)
(( ${#PREIMAGE_BLOBS[@]} > 0 )) || die "callsites.patch has no index lines; regenerate it with 'git diff --full-index'."
for b in "${PREIMAGE_BLOBS[@]}"; do
    # Abbreviated IDs cannot be fetched on demand from a promisor remote.
    [[ ${#b} -eq 40 || ${#b} -eq 64 ]] || die "callsites.patch uses abbreviated blob id '${b}'; regenerate it with 'git diff --full-index'."
done

missing_blobs() {
    local b
    for b in "${PREIMAGE_BLOBS[@]}"; do
        # GIT_NO_LAZY_FETCH keeps partial clones honest: report, don't fetch one by one.
        GIT_NO_LAZY_FETCH=1 git cat-file -e "${b}^{blob}" 2>/dev/null || printf '%s\n' "${b}"
    done
}

mapfile -t MISSING < <(missing_blobs)
if (( ${#MISSING[@]} > 0 )); then
    log_warn "${#MISSING[@]} preimage blob(s) absent (shallow/partial clone); fetching ${PATCH_BASE} from origin..."
    git remote get-url origin >/dev/null 2>&1 || die "No 'origin' remote to fetch patch base ${PATCH_BASE} from."
    depth_args=()
    # Only deepen shallow repositories; never turn a full clone into a shallow one.
    [[ "$(git rev-parse --is-shallow-repository)" == "true" ]] && depth_args=(--depth=1)
    git fetch --quiet --no-tags "${depth_args[@]}" origin \
        "+refs/tags/${PATCH_BASE}:refs/tags/${PATCH_BASE}" ||
        die "Failed to fetch patch base tag ${PATCH_BASE} from origin."
    mapfile -t MISSING < <(missing_blobs)
    # Partial (--filter=blob:none) clones still lack blob contents: fetch exactly those from the promisor.
    if (( ${#MISSING[@]} > 0 )) && [[ -n "$(git config --get remote.origin.promisor || true)" ]]; then
        for b in "${MISSING[@]}"; do git cat-file blob "${b}" >/dev/null 2>&1 || true; done
        mapfile -t MISSING < <(missing_blobs)
    fi
    (( ${#MISSING[@]} == 0 )) || die "Preimage blobs still missing after fetching ${PATCH_BASE}: ${MISSING[*]}"
fi
log_info "  All ${#PREIMAGE_BLOBS[@]} preimage blobs available; 3-way merge is fully enabled."

# ------------------------------------------------------------------------------
# Step 1: Remove dedicated sponsor/ad files
# ------------------------------------------------------------------------------
log_info "Step 1/4: Removing dedicated sponsor and advertisement files..."
while IFS= read -r rel_path || [[ -n "${rel_path}" ]]; do
    rel_path="${rel_path%$'\r'}"
    [[ -z "${rel_path}" || "${rel_path}" == \#* ]] && continue
    if [[ -e "${rel_path}" ]]; then
        git rm -r -q -- "${rel_path}"
        log_info "  Removed: ${rel_path}"
    else
        log_warn "  Listed for removal but absent upstream: ${rel_path}"
    fi
done < "${REMOVE_LIST}"

# Clean up empty directories left behind
rmdir frontend/src/components/sponsor frontend/src/pages/sponsors 2>/dev/null || true

# ------------------------------------------------------------------------------
# Step 2: Apply 3-way minimal call-sites patch + context-free semantic cleanup
# ------------------------------------------------------------------------------
log_info "Step 2/4: Applying 3-way call-sites patch (callsites.patch)..."
apply_err="$(mktemp)"
if ! git apply --3way --whitespace=nowarn "${CALLSITES_PATCH}" 2>"${apply_err}"; then
    err_text="$(cat "${apply_err}")"
    rm -f "${apply_err}"
    printf '%s\n' "${err_text}" >&2
    conflict_files="$(git diff --name-only --diff-filter=U || true)"
    if [[ -z "${conflict_files}" ]]; then
        conflict_files="$(printf '%s\n' "${err_text}" | sed -n -E 's/^error: patch failed: ([^:]+):.*$/\1/p' | sort -u)"
    fi
    log_error "git apply --3way failed on callsites.patch: upstream changed a call site in a conflicting way."
    log_error "Regenerate patches/callsites.patch against the new upstream tag (see README, 'Regenerating the patch')."
    git status --short | grep -v '^D ' >&2 || true
    write_diag "git apply --3way failed on patches/callsites.patch" "${err_text}" "${conflict_files}"
    exit 1
fi
rm -f "${apply_err}"

# 2.2 Context-independent mechanical removals (reduces future upstream conflict
#     surface when adjacent CSS, Vite routes, OpenAPI structs or locales churn).
python3 - <<'PY'
import glob, json, os, re, sys

# (a) Vite dev proxy: strip |sponsors route token
vite_path = "frontend/vite.config.js"
if os.path.isfile(vite_path):
    s = open(vite_path, encoding="utf-8").read()
    s2 = s.replace("|sponsors|", "|").replace("(sponsors|", "(").replace("|sponsors)", ")")
    if s2 != s:
        open(vite_path, "w", encoding="utf-8").write(s2)

# (b) OpenAPI/Zod codegen allowlist: strip "Sponsor" and "SponsorList" entries
oa_path = "tools/openapigen/main.go"
if os.path.isfile(oa_path):
    s = open(oa_path, encoding="utf-8").read()
    s2 = re.sub(r',\s*"SponsorList"', "", s)
    s2 = re.sub(r',\s*"Sponsor"', "", s2)
    s2 = re.sub(r'"Sponsor",\s*', "", s2)
    s2 = re.sub(r'"SponsorList",\s*', "", s2)
    if s2 != s:
        open(oa_path, "w", encoding="utf-8").write(s2)

# (c) Dead sponsor/donate CSS rules & selector-list entries
def strip_css_selectors(text, target_re):
    # First remove standalone rule blocks whose selector list only targets sponsor/donate.
    def _clean_block(m):
        sel_block, body = m.group(1), m.group(2)
        raw_sels = [x.strip() for x in sel_block.split(",")]
        kept = [x for x in raw_sels if x and not target_re.search(x)]
        if len(kept) == len(raw_sels):
            return m.group(0)
        if not kept:
            return ""
        # Preserve multi-line formatting of the selector list
        lead = re.match(r"^\s*", sel_block).group(0)
        return f"{lead}" + ",\n".join(kept) + " {" + body + "}"
    cleaned = re.sub(r"(?m)([^{}@/;]+?)\{([^{}]*)\}", _clean_block, text)
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned)
    return cleaned.rstrip("\n") + "\n"

css_targets = [
    ("frontend/src/layouts/AppSidebar.css", re.compile(r"\.sidebar-donate\b")),
    ("frontend/src/pages/login/LoginPage.css", re.compile(r"\.login-sponsor\b")),
    ("frontend/src/styles/page-shell.css", re.compile(r"\.sponsors-page\b")),
]
for css_path, pat in css_targets:
    if os.path.isfile(css_path):
        orig = open(css_path, encoding="utf-8").read()
        updated = strip_css_selectors(orig, pat)
        if updated != orig:
            open(css_path, "w", encoding="utf-8").write(updated)

# (d) Prune dead sponsor/donate i18n keys from every locale (all 14+ locales)
files = sorted(glob.glob("internal/web/translation/*.json"))
if not files:
    sys.exit("[CLEAN] ERROR: no translation files found under internal/web/translation/")
for path in files:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    if isinstance(data.get("menu"), dict):
        data["menu"].pop("donate", None)
        data["menu"].pop("sponsors", None)
    if isinstance(data.get("pages"), dict):
        data["pages"].pop("sponsors", None)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
print(f"[CLEAN] Semantic cleanup complete (vite proxy, openapigen, 3 CSS files, {len(files)} locale files).")
PY

# ------------------------------------------------------------------------------
# Step 3: Redirect self-update & release endpoints to CLEAN_REPO
# ------------------------------------------------------------------------------
log_info "Step 3/4: Redirecting panel & CLI update URLs to ${CLEAN_REPO}..."

# 3.1 Go backend self-updater (internal/web/service/panel/panel.go)
sed -i \
    -e "s|https://raw.githubusercontent.com/MHSanaei/3x-ui/main/update.sh|https://raw.githubusercontent.com/${CLEAN_REPO}/main/update.sh|g" \
    -e "s|https://api.github.com/repos/MHSanaei/3x-ui/releases|https://api.github.com/repos/${CLEAN_REPO}/releases|g" \
    internal/web/service/panel/panel.go

# 3.2 Shell scripts (x-ui.sh, update.sh, install.sh) and their release-URL tests
for sh_file in x-ui.sh update.sh install.sh; do
    if [[ -f "${sh_file}" ]]; then
        sed -i \
            -e "s|raw.githubusercontent.com/MHSanaei/3x-ui|raw.githubusercontent.com/${CLEAN_REPO}|g" \
            -e "s|raw.githubusercontent.com/mhsanaei/3x-ui|raw.githubusercontent.com/${CLEAN_REPO}|g" \
            -e "s|api.github.com/repos/MHSanaei/3x-ui|api.github.com/repos/${CLEAN_REPO}|g" \
            -e "s|api.github.com/repos/mhsanaei/3x-ui|api.github.com/repos/${CLEAN_REPO}|g" \
            -e "s|github.com/MHSanaei/3x-ui/releases|github.com/${CLEAN_REPO}/releases|g" \
            -e "s|github.com/mhsanaei/3x-ui/releases|github.com/${CLEAN_REPO}/releases|g" \
            -e "s|/${CLEAN_REPO}/master/install.sh|/${CLEAN_REPO}/main/install.sh|g" \
            "${sh_file}"
    fi
done
if [[ -f scripts_install_update_test.go ]]; then
    sed -i \
        -e "s|github.com/MHSanaei/3x-ui/releases|github.com/${CLEAN_REPO}/releases|g" \
        -e "s|github.com/mhsanaei/3x-ui/releases|github.com/${CLEAN_REPO}/releases|g" \
        scripts_install_update_test.go
fi

# 3.3 Inject `x-ui backup` and `x-ui rollback` subcommands into x-ui.sh if not already present
if ! grep -q '"backup")' x-ui.sh; then
    [[ "$(grep -c '^        "update")$' x-ui.sh)" -eq 1 ]] ||
        die "x-ui.sh no longer has exactly one top-level '\"update\")' dispatcher entry; cannot inject backup/rollback."
    sed -i 's|^        "update")$|        "backup")\n            /usr/local/x-ui/scripts/backup.sh "${@:2}"\n            ;;\n        "rollback")\n            /usr/local/x-ui/scripts/rollback.sh "${@:2}"\n            ;;\n        "update")|' x-ui.sh
fi

# ------------------------------------------------------------------------------
# Step 4: Strict Semantic Guard (Zero-Ad & Anti-Overwrite Verification)
# ------------------------------------------------------------------------------
log_info "Step 4/4: Running strict semantic guard checks..."
git add -A

# 4.1 Unresolved merge conflicts anywhere in the tree
if git grep -n -E '^(<<<<<<<|>>>>>>>)( |$)' -- . ':!*.md' ':!*.mdx' 2>/dev/null; then
    die "Unresolved 3-way merge conflict markers detected!"
fi

# 4.2 No dedicated sponsor/ad source files may survive (catches new or renamed upstream files)
if git ls-files -- internal frontend/src tools main.go | grep -i -E '(^|/)[^/]*sponsor[^/]*$|/sponsors?/'; then
    die "Guard failed: sponsor/ad source files still present (update patches/remove-files.txt)."
fi

# 4.3 Zero sponsor/ad/donate references in application source code.
#     generated/ is rebuilt by openapigen (and checked after frontend build).
#     MTProto "adTag" (Telegram sponsored channel of the user's own proxy) is a
#     protocol feature, not a panel advertisement, and is intentionally kept.
FORBIDDEN_PATTERN='SponsorSlot|SponsorCard|SponsorList|useSponsorsQuery|GetSponsors|GetSponsorLogo|sponsorLogo|DonateButton|DONATE_URL|donate\.sanaei|sponsors\.sanaei|MHSanaei/sponsors|pages/sponsors|lib/sponsors|components/sponsor|"/sponsors|/sponsors/logo|menu\.sponsors|menu\.donate|sidebar-donate|login-sponsor|sponsors-page|keys\.sponsors|[|]sponsors[|]'
if git grep -n -E "${FORBIDDEN_PATTERN}" -- \
    internal frontend/src frontend/vite.config.js main.go tools \
    ':!frontend/src/generated' 2>/dev/null; then
    die "Guard failed: Residual sponsor/ad/donate references found in source code!"
fi
if git grep -n -E '"(donate|sponsors)"\s*:' -- internal/web/translation 2>/dev/null; then
    die "Guard failed: Residual sponsor/donate translation keys found!"
fi

# 4.4 No outbound request to any sponsor feed remains in Go code
if git grep -n -i -E 'sponsors\.json|/sponsors/(3X|logos)' -- '*.go' 2>/dev/null; then
    die "Guard failed: backend still references a remote sponsor feed!"
fi

# 4.5 panel.go self-updater must point to CLEAN_REPO only
grep -qF "https://raw.githubusercontent.com/${CLEAN_REPO}/main/update.sh" internal/web/service/panel/panel.go ||
    die "Guard failed: panelUpdaterURL in panel.go was not redirected to ${CLEAN_REPO}!"
grep -qF "https://api.github.com/repos/${CLEAN_REPO}/releases" internal/web/service/panel/panel.go &&
    grep -qF '/latest' internal/web/service/panel/panel.go ||
    die "Guard failed: fetchPanelRelease URL in panel.go was not redirected to ${CLEAN_REPO}!"
if grep -n -i "MHSanaei/3x-ui" internal/web/service/panel/panel.go | grep -v 'github.com/mhsanaei/3x-ui/v3/'; then
    die "Guard failed: panel.go still contains a reference to MHSanaei/3x-ui!"
fi

# 4.6 CLI scripts must not fetch code or releases from the upstream repo
for sh_file in x-ui.sh update.sh install.sh; do
    [[ -f "${sh_file}" ]] || continue
    if grep -n -i -E '(raw\.githubusercontent\.com|api\.github\.com/repos|github\.com)/mhsanaei/3x-ui(/|\b)' "${sh_file}" |
        grep -v -i 'github.com/mhsanaei/3x-ui/v3/'; then
        die "Guard failed: ${sh_file} still points at MHSanaei/3x-ui for updates!"
    fi
done
grep -q '"backup")' x-ui.sh && grep -q '"rollback")' x-ui.sh ||
    die "Guard failed: x-ui backup/rollback subcommands missing from x-ui.sh!"

PATCHED_TREE="$(git write-tree)"
if [[ -n "${CLEAN_TREE_OUT:-}" ]]; then
    printf '%s\n' "${PATCHED_TREE}" > "${CLEAN_TREE_OUT}"
fi
log_info "Patched source tree: ${PATCHED_TREE}"
log_info "All transformations and semantic guards passed successfully!"
