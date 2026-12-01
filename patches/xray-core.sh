#!/usr/bin/env bash
# ==============================================================================
# 3X-UI Clean — Xray-core version resolution & verified download
#
#   xray-core.sh version <upstream-dir>
#       Print the Xray-core tag pinned by upstream's own .github/workflows/release.yml.
#       Fails (non-zero, no output) if the pin is missing or ambiguous. There is
#       deliberately NO fallback version: a silent fallback would ship a stale core.
#
#   xray-core.sh fetch <vX.Y.Z> <platform> <dest-dir>
#       Download the matching Linux Xray-core zip, verify its SHA2-256 against the
#       official .dgst file, unzip into <dest-dir>, and check `xray version`
#       (natively on amd64; via file(1) architecture check elsewhere).
# ==============================================================================
set -Eeuo pipefail

die() { echo "[XRAY-CORE] ERROR: $*" >&2; exit 1; }

cmd="${1:-}"
case "${cmd}" in
version)
    up="${2:?usage: xray-core.sh version <upstream-dir>}"
    wf="${up}/.github/workflows/release.yml"
    [[ -f "${wf}" ]] || die "upstream release workflow not found: ${wf}"
    mapfile -t pins < <(grep -oE 'XTLS/Xray-core/releases/download/v[0-9]+\.[0-9]+\.[0-9]+/' "${wf}" |
        sed -E 's#.*/download/(v[0-9.]+)/#\1#' | sort -u)
    (( ${#pins[@]} == 1 )) ||
        die "expected exactly one Xray-core pin in ${wf}, found ${#pins[@]}: ${pins[*]:-none}"
    printf '%s\n' "${pins[0]}"
    ;;
fetch)
    ver="${2:?usage: xray-core.sh fetch <vX.Y.Z> <platform> <dest-dir>}"
    platform="${3:?platform required}"
    dest="${4:?dest-dir required}"
    [[ "${ver}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid Xray-core version '${ver}'"
    case "${platform}" in
        amd64) zip="Xray-linux-64.zip";          want="x86-64" ;;
        arm64) zip="Xray-linux-arm64-v8a.zip";   want="aarch64" ;;
        armv7) zip="Xray-linux-arm32-v7a.zip";   want="ARM" ;;
        armv6) zip="Xray-linux-arm32-v6.zip";    want="ARM" ;;
        armv5) zip="Xray-linux-arm32-v5.zip";    want="ARM" ;;
        386)   zip="Xray-linux-32.zip";          want="80386" ;;
        s390x) zip="Xray-linux-s390x.zip";       want="S/390" ;;
        *) die "unsupported platform '${platform}'" ;;
    esac
    base="https://github.com/XTLS/Xray-core/releases/download/${ver}"
    mkdir -p "${dest}"
    tmp="$(mktemp -d)"
    trap 'rm -rf -- "${tmp}"' EXIT
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 -o "${tmp}/${zip}" "${base}/${zip}" ||
        die "download failed: ${base}/${zip}"
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 -o "${tmp}/${zip}.dgst" "${base}/${zip}.dgst" ||
        die "digest download failed: ${base}/${zip}.dgst"
    expected="$(sed -n -E 's/^SHA2-256= *([0-9a-f]{64})$/\1/p' "${tmp}/${zip}.dgst" | head -n1)"
    actual="$(sha256sum "${tmp}/${zip}" | awk '{print $1}')"
    [[ -n "${expected}" && "${expected}" == "${actual}" ]] ||
        die "SHA2-256 mismatch for ${zip}: expected '${expected}', got '${actual}'"
    unzip -q -o "${tmp}/${zip}" -d "${dest}"
    [[ -x "${dest}/xray" ]] || chmod +x "${dest}/xray"
    file -b "${dest}/xray" | grep -q "${want}" || die "xray binary architecture mismatch (want ${want}): $(file -b "${dest}/xray")"
    if [[ "${platform}" == "amd64" && "$(uname -m)" == "x86_64" ]]; then
        got="$("${dest}/xray" version | head -n1 | awk '{print $2}')"
        [[ "v${got}" == "${ver}" ]] || die "xray reports version ${got}, expected ${ver}"
    fi
    echo "[XRAY-CORE] ${zip} ${ver} verified (sha256 ${actual})"
    ;;
*)
    die "usage: xray-core.sh {version <upstream-dir> | fetch <vX.Y.Z> <platform> <dest-dir>}"
    ;;
esac
