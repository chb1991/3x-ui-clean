#!/usr/bin/env bash
# ==============================================================================
# 3X-UI Clean — Release package assembly (shared by CI and local qualification)
#
# Usage:
#   build-package.sh <patched-src> <platform> <release-tag> <xray-version> <out-dir> <source-archive>
#
# Preconditions: <patched-src> was produced by prepare-upstream.sh and its
# frontend was already built (internal/web/dist present).
#
# Produces in <out-dir>:
#   x-ui-linux-<platform>.tar.gz(.sha256)                         panel/online-update package
#   3x-ui-clean-<tag>-linux-<platform>-offline.tar.gz(.sha256)    full offline installer bundle
#
# Environment:
#   TOOLCHAIN_CACHE  directory to cache Bootlin musl toolchains (default /tmp/bootlin)
# ==============================================================================
set -Eeuo pipefail

SRC="$(readlink -f "${1:?patched-src}")"
PLATFORM="${2:?platform}"
TAG="${3:?release-tag}"
XRAY_VERSION="${4:?xray-version}"
OUT="$(mkdir -p "${5:?out-dir}" && readlink -f "$5")"
SOURCE_ARCHIVE="$(readlink -f "${6:?source-archive}")"
CLEAN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN_CACHE="${TOOLCHAIN_CACHE:-/tmp/bootlin}"

die() { echo "[PACKAGE] ERROR: $*" >&2; exit 1; }
CURL_RETRY=(--retry 5 --retry-all-errors --retry-delay 3)

[[ -s "${SOURCE_ARCHIVE}" && -s "${SOURCE_ARCHIVE}.sha256" ]] || die "GPL source archive (and .sha256) required: ${SOURCE_ARCHIVE}"
[[ -d "${SRC}/internal/web/dist" ]] || die "frontend not built (missing ${SRC}/internal/web/dist)"
[[ "v$(tr -d '[:space:]' < "${SRC}/internal/config/version")" == "${TAG}" ]] || die "source version does not match ${TAG}"

export CGO_ENABLED=1 GOOS=linux GOARCH="${PLATFORM}"
case "${PLATFORM}" in
    amd64) BOOTLIN_ARCH="x86-64" ;;
    arm64) BOOTLIN_ARCH="aarch64" ;;
    armv7) BOOTLIN_ARCH="armv7-eabihf"; export GOARCH=arm GOARM=7 ;;
    armv6) BOOTLIN_ARCH="armv6-eabihf"; export GOARCH=arm GOARM=6 ;;
    armv5) BOOTLIN_ARCH="armv5-eabi";   export GOARCH=arm GOARM=5 ;;
    386)   BOOTLIN_ARCH="x86-i686" ;;
    s390x) BOOTLIN_ARCH="s390x-z13" ;;
    *) die "unsupported platform ${PLATFORM}" ;;
esac

# --- Bootlin musl cross toolchain (same source as upstream release.yml) -------
mkdir -p "${TOOLCHAIN_CACHE}"
TOOLCHAIN_DIR="$(find "${TOOLCHAIN_CACHE}" -maxdepth 1 -type d -name "${BOOTLIN_ARCH}--musl--stable-*" | sort -r | head -n1)"
if [[ -z "${TOOLCHAIN_DIR}" ]]; then
    TARBALL_BASE="https://toolchains.bootlin.com/downloads/releases/toolchains/${BOOTLIN_ARCH}/tarballs/"
    TARBALL="$(curl -fsSL "${CURL_RETRY[@]}" "${TARBALL_BASE}" | grep -oE "${BOOTLIN_ARCH}--musl--stable-[^\"]+\.tar\.xz" | sort -r | head -n1)"
    [[ -n "${TARBALL}" ]] || die "failed to locate Bootlin musl toolchain for ${BOOTLIN_ARCH}"
    curl -fsSL "${CURL_RETRY[@]}" "${TARBALL_BASE}${TARBALL}" | tar -xJ -C "${TOOLCHAIN_CACHE}"
    TOOLCHAIN_DIR="$(find "${TOOLCHAIN_CACHE}" -maxdepth 1 -type d -name "${BOOTLIN_ARCH}--musl--stable-*" | sort -r | head -n1)"
fi
export PATH="${TOOLCHAIN_DIR}/bin:${PATH}"
CC="$(find "${TOOLCHAIN_DIR}/bin" -name '*-gcc.br_real' -type f -executable | head -n1)"
[[ -n "${CC}" ]] || die "no gcc.br_real in ${TOOLCHAIN_DIR}/bin"
export CC

# --- Static stable binary (no buildCommit => config.IsDevBuild() == false) ----
WORK="$(mktemp -d)"
trap 'rm -rf -- "${WORK}"' EXIT
( cd "${SRC}" && go build -trimpath -buildvcs=false -ldflags "-w -s -linkmode external -extldflags '-static'" -o "${WORK}/x-ui-bin" . )
file -b "${WORK}/x-ui-bin" | grep -q 'statically linked' || die "binary is not statically linked: $(file -b "${WORK}/x-ui-bin")"
if grep -a -q -E 'MHSanaei/sponsors|donate\.sanaei\.dev' "${WORK}/x-ui-bin"; then
    die "binary still embeds sponsor/donate endpoints"
fi
grep -a -q "api.github.com/repos/${CLEAN_REPO:-chb1991/3x-ui-clean}/releases" "${WORK}/x-ui-bin" ||
    die "binary does not embed the clean self-update source"
grep -a -q "raw.githubusercontent.com/${CLEAN_REPO:-chb1991/3x-ui-clean}/main/update.sh" "${WORK}/x-ui-bin" ||
    die "binary does not embed the clean panel updater URL"

PKG="${WORK}/x-ui"
mkdir -p "${PKG}/bin"
cp "${WORK}/x-ui-bin" "${PKG}/x-ui"
cp "${SRC}/x-ui.service.debian" "${SRC}/x-ui.service.arch" "${SRC}/x-ui.service.rhel" "${SRC}/x-ui.rc" "${SRC}/x-ui.sh" "${PKG}/"
chmod 0755 "${PKG}/x-ui" "${PKG}/x-ui.sh"

# --- Bundled runtime: Xray-core (pinned by upstream, checksum-verified) -------
bash "${CLEAN_ROOT}/patches/xray-core.sh" fetch "${XRAY_VERSION}" "${PLATFORM}" "${WORK}/xray"
mv "${WORK}/xray/xray" "${PKG}/bin/xray-linux-${PLATFORM}"
cp "${WORK}/xray/LICENSE" "${PKG}/bin/LICENSE.xray" 2>/dev/null || true

fetch() { curl -fsSL "${CURL_RETRY[@]}" -o "$1" "$2" || die "download failed: $2"; [[ -s "$1" ]] || die "empty download: $2"; }
fetch "${PKG}/bin/geoip.dat"      https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat
fetch "${PKG}/bin/geosite.dat"    https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat
fetch "${PKG}/bin/geoip_IR.dat"   https://github.com/chocolate4u/Iran-v2ray-rules/releases/latest/download/geoip.dat
fetch "${PKG}/bin/geosite_IR.dat" https://github.com/chocolate4u/Iran-v2ray-rules/releases/latest/download/geosite.dat
fetch "${PKG}/bin/geoip_RU.dat"   https://github.com/runetfreedom/russia-v2ray-rules-dat/releases/latest/download/geoip.dat
fetch "${PKG}/bin/geosite_RU.dat" https://github.com/runetfreedom/russia-v2ray-rules-dat/releases/latest/download/geosite.dat

case "${PLATFORM}" in
    amd64|arm64|armv7|armv6|386)
        MTG_VER="$(curl -fsS "${CURL_RETRY[@]}" -o /dev/null -w '%{redirect_url}' https://github.com/mhsanaei/mtg-multi/releases/latest | sed -n 's#.*/releases/tag/##p')"
        [[ "${MTG_VER}" =~ ^v[0-9] ]] || die "could not resolve mtg-multi release"
        MTG_PKG="mtg-multi-${MTG_VER#v}-linux-${PLATFORM}"
        fetch "${WORK}/${MTG_PKG}.tar.gz" "https://github.com/mhsanaei/mtg-multi/releases/download/${MTG_VER}/${MTG_PKG}.tar.gz"
        tar -xzf "${WORK}/${MTG_PKG}.tar.gz" -C "${WORK}"
        mv "${WORK}/${MTG_PKG}/mtg-multi" "${PKG}/bin/mtg-linux-${PLATFORM}"
        ;;
esac

# --- 1. Panel / online-update package ----------------------------------------
APP_TAR="x-ui-linux-${PLATFORM}.tar.gz"
tar -C "${WORK}" --owner=0 --group=0 -czf "${OUT}/${APP_TAR}" x-ui
( cd "${OUT}" && sha256sum "${APP_TAR}" > "${APP_TAR}.sha256" )

# --- 2. Self-contained offline bundle (scripts + GPL corresponding source) ----
OFF="${WORK}/3x-ui-clean-offline"
mkdir -p "${OFF}/scripts"
cp "${OUT}/${APP_TAR}" "${OUT}/${APP_TAR}.sha256" "${OFF}/"
cp "${CLEAN_ROOT}"/scripts/*.sh "${OFF}/scripts/"
cp "${CLEAN_ROOT}/install.sh" "${CLEAN_ROOT}/update.sh" "${PKG}/x-ui.sh" "${CLEAN_ROOT}/LICENSE" "${CLEAN_ROOT}/README.md" "${OFF}/"
cp "${SOURCE_ARCHIVE}" "${SOURCE_ARCHIVE}.sha256" "${OFF}/"
chmod 0755 "${OFF}"/*.sh "${OFF}/scripts/"*.sh
OFF_TAR="3x-ui-clean-${TAG}-linux-${PLATFORM}-offline.tar.gz"
tar -C "${WORK}" --owner=0 --group=0 -czf "${OUT}/${OFF_TAR}" 3x-ui-clean-offline
( cd "${OUT}" && sha256sum "${OFF_TAR}" > "${OFF_TAR}.sha256" )

echo "[PACKAGE] ${PLATFORM}: $(cd "${OUT}" && cat "${APP_TAR}.sha256" "${OFF_TAR}.sha256")"
