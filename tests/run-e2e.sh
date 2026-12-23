#!/usr/bin/env bash
# ==============================================================================
# Host-side driver for the real-systemd Debian E2E tests (ephemeral containers).
#
#   tests/run-e2e.sh <debian-major> upgrade <old-offline-bundle> <new-offline-bundle> <old-ver> <new-ver> <xray-ver>
#   tests/run-e2e.sh <debian-major> fresh   <new-offline-bundle> <new-ver> <xray-ver>
#
# Each bundle must sit next to its <bundle>.sha256. Artifacts/logs are copied to
# ${E2E_ARTIFACTS:-./e2e-artifacts}/<debian>-<scenario>-<arch>/.
# The container is always destroyed afterwards. Nothing touches the host's x-ui.
# ==============================================================================
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEB="${1:?debian major (12|13)}"; shift
SCENARIO="${1:?scenario}"; shift
ARCH="$(uname -m)"
NAME="xui-e2e-${DEB}-${SCENARIO}-$$"
IMAGE="xui-clean-e2e:debian${DEB}"
OUT="${E2E_ARTIFACTS:-${ROOT}/e2e-artifacts}/debian${DEB}-${SCENARIO}-${ARCH}"
mkdir -p "${OUT}"

if [[ "${E2E_REBUILD_IMAGE:-0}" == "1" ]] || ! docker image inspect "${IMAGE}" >/dev/null 2>&1; then
    docker build -q --build-arg "DEBIAN=${DEB}" -t "${IMAGE}" -f "${ROOT}/tests/e2e/Dockerfile" "${ROOT}/tests/e2e" >/dev/null
fi

cleanup() {
    docker cp "${NAME}:/var/tmp/e2e-artifacts/." "${OUT}/" >/dev/null 2>&1 || true
    docker exec "${NAME}" journalctl --no-pager -u x-ui -n 300 > "${OUT}/journal-x-ui.log" 2>&1 || true
    docker rm -f "${NAME}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker run -d --name "${NAME}" --privileged --cgroupns=host \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock \
    -e container=docker "${IMAGE}" >/dev/null

for _ in $(seq 1 60); do
    state="$(docker exec "${NAME}" systemctl is-system-running 2>/dev/null || true)"
    [[ "${state}" == running || "${state}" == degraded ]] && break
    sleep 1
done
echo "[E2E] Debian $(docker exec "${NAME}" cat /etc/debian_version) / ${ARCH} / systemd: ${state:-unknown}"

docker exec "${NAME}" mkdir -p /work/tests /work/bundles
docker cp "${ROOT}/tests/e2e" "${NAME}:/work/tests/"
args=()
for a in "$@"; do
    if [[ -f "${a}" ]]; then
        docker cp "${a}" "${NAME}:/work/bundles/"
        docker cp "${a}.sha256" "${NAME}:/work/bundles/"
        args+=("/work/bundles/$(basename "${a}")")
    else
        args+=("${a}")
    fi
done
docker exec -e CLEAN_REPO="${CLEAN_REPO:-chb1991/3x-ui-clean}" "${NAME}" \
    bash /work/tests/e2e/upgrade-scenario.sh "${SCENARIO}" "${args[@]}" 2>&1 | tee "${OUT}/scenario.log"
