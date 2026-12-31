#!/usr/bin/env bash
# Runtime API route, security, MCP & self-update smoke test for a patched x-ui binary.
#
#   tests/runtime-smoke.sh <path/to/x-ui>
#
# Boots the binary against a throwaway database (never touches /etc/x-ui),
# then probes real HTTP routes:
#   * panel SPA + csrf-token + login + session API work (default admin/admin),
#   * unsafe request without CSRF header is rejected,
#   * unauthenticated API & MCP endpoints are rejected,
#   * API token scope enforcement: `monitor` can read status, cannot write inbounds (403),
#   * native MCP server: default-disabled (404 gate), enabled -> JSON-RPC initialize succeeds,
#   * removed sponsor surface (/sponsors, /sponsors/logo/*, SPA page) is gone (404),
#   * served HTML/JS/CSS contains no sponsor/donate markup,
#   * binary embeds CLEAN_REPO self-update URLs and no upstream MHSanaei/3x-ui update URLs.
set -euo pipefail

BIN="$(readlink -f "${1:?usage: runtime-smoke.sh <x-ui-binary>}")"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLEAN_REPO="${CLEAN_REPO:-chb1991/3x-ui-clean}"
WORK="$(mktemp -d)"
PORT="${SMOKE_PORT:-$(( 20000 + RANDOM % 20000 ))}"
BASE="http://127.0.0.1:${PORT}/"
PID=""

cleanup() {
  [[ -n "${PID}" ]] && kill "${PID}" 2>/dev/null && wait "${PID}" 2>/dev/null || true
  rm -rf "${WORK}"
}
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; [[ -f "${WORK}/x-ui.out" ]] && tail -n 60 "${WORK}/x-ui.out" >&2; exit 1; }

mkdir -p "${WORK}/db" "${WORK}/log" "${WORK}/bin"
export XUI_DB_FOLDER="${WORK}/db" XUI_LOG_FOLDER="${WORK}/log" XUI_BIN_FOLDER="${WORK}/bin"

ver="$("${BIN}" -v)"
echo "binary version: ${ver}"

# Verify embedded self-update source and zero sponsor feed in the compiled binary
grep -a -q "api.github.com/repos/${CLEAN_REPO}/releases" "${BIN}" || fail "binary missing ${CLEAN_REPO} releases API URL"
grep -a -q "raw.githubusercontent.com/${CLEAN_REPO}/main/update.sh" "${BIN}" || fail "binary missing ${CLEAN_REPO} update.sh URL"
if grep -a -q -E 'api\.github\.com/repos/MHSanaei/3x-ui|raw\.githubusercontent\.com/MHSanaei/3x-ui|MHSanaei/sponsors|donate\.sanaei\.dev' "${BIN}"; then
  fail "binary embeds upstream update or sponsor/donate URL"
fi
echo "PASS: binary self-update URLs point exclusively to ${CLEAN_REPO}"

# Listen on loopback only (same as a Cloudflare-Tunnel / local-listen deployment).
SMOKE_USER="smokeadmin"
SMOKE_PASS="Smoke-Passw0rd-42"
"${BIN}" setting -port "${PORT}" -listenIP 127.0.0.1 -username "${SMOKE_USER}" -password "${SMOKE_PASS}" >/dev/null
ADMIN_TOK="$("${BIN}" setting -getApiToken=true -tokenName smoke-admin -tokenScope admin | awk '/^apiToken:/{print $2}')"
MON_TOK="$("${BIN}" setting -getApiToken=true -tokenName smoke-mon -tokenScope monitor | awk '/^apiToken:/{print $2}')"
[[ -n "${ADMIN_TOK}" && -n "${MON_TOK}" ]] || fail "could not mint admin/monitor API tokens"

start_panel() {
  XUI_PORT="${PORT}" "${BIN}" >"${WORK}/x-ui.out" 2>&1 &
  PID=$!
  for _ in $(seq 1 60); do
    kill -0 "${PID}" 2>/dev/null || fail "x-ui exited during start-up"
    curl -fsS -o /dev/null "${BASE}" 2>/dev/null && return 0
    sleep 1
  done
  fail "panel did not come up on ${BASE}"
}

start_panel
curl -fsS -o "${WORK}/index.html" "${BASE}" || fail "panel did not serve index on ${BASE}"
echo "PASS: panel listening on ${BASE}"

# Must not be reachable on a non-loopback address.
if ss -ltnH 2>/dev/null | awk '{print $4}' | grep -E ":${PORT}\$" | grep -vqE '^(127\.0\.0\.1|\[::1\]):'; then
  fail "panel bound to a non-loopback address despite -listenIP 127.0.0.1"
fi

py() { python3 "${HERE}/e2e/xui_api.py" "$@"; }

# Session auth + CSRF enforcement
py status "${BASE}csrf-token" 200
py login "${BASE}" "${SMOKE_USER}" "${SMOKE_PASS}"

# Unauthenticated API & MCP must be rejected
unauth_api="$(curl -s -o /dev/null -w '%{http_code}' "${BASE}panel/api/server/status")"
[[ "${unauth_api}" == "401" || "${unauth_api}" == "404" || "${unauth_api}" == "302" ]] || fail "unauthenticated API returned HTTP ${unauth_api}"
unauth_mcp="$(curl -s -o /dev/null -w '%{http_code}' -X POST "${BASE}panel/api/mcp")"
[[ "${unauth_mcp}" == "401" || "${unauth_mcp}" == "404" ]] || fail "unauthenticated MCP returned HTTP ${unauth_mcp}"
echo "PASS: unauthenticated API (${unauth_api}) and MCP (${unauth_mcp}) rejected"

# API token scope control: monitor can read status, forbidden on write endpoint
mon_read="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${MON_TOK}" "${BASE}panel/api/server/status")"
[[ "${mon_read}" == "200" ]] || fail "monitor token could not read server/status (HTTP ${mon_read})"
mon_write="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer ${MON_TOK}" "${BASE}panel/api/inbounds/add")"
[[ "${mon_write}" == "403" ]] || fail "monitor token was not forbidden on inbounds/add (HTTP ${mon_write})"
adm_read="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${ADMIN_TOK}" "${BASE}panel/api/server/status")"
[[ "${adm_read}" == "200" ]] || fail "admin token could not read server/status (HTTP ${adm_read})"
echo "PASS: API token scopes enforced (monitor read=200, monitor write=403, admin read=200)"

# Native MCP: closed by default (404 even with admin token), responds to JSON-RPC initialize when enabled
mcp_off="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer ${ADMIN_TOK}" \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}' \
  "${BASE}panel/api/mcp")"
[[ "${mcp_off}" == "404" ]] || fail "MCP endpoint should be 404 while disabled, got ${mcp_off}"
# Direct fixture writes bypass the v3.13 settings cache. Reopen the database
# in a fresh panel process so the enabled probe reads the persisted setting.
kill -TERM "${PID}"
wait "${PID}" || [[ "$?" == 143 ]] || fail "panel failed during shutdown"
PID=""
python3 - "${WORK}/db/x-ui.db" <<'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1], timeout=15)
con.execute("DELETE FROM settings WHERE key='mcpEnable'")
con.execute("INSERT INTO settings(key, value) VALUES('mcpEnable', 'true')")
con.commit()
con.close()
PY
start_panel
mcp_body="$(curl -sS -w '\n%{http_code}' -X POST -H "Authorization: Bearer ${ADMIN_TOK}" \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}' \
  "${BASE}panel/api/mcp")"
mcp_code="$(echo "${mcp_body}" | tail -n1)"
[[ "${mcp_code}" == "200" ]] || fail "enabled MCP initialize returned HTTP ${mcp_code}: ${mcp_body}"
echo "${mcp_body}" | grep -q '"serverInfo"' || fail "MCP initialize response missing serverInfo: ${mcp_body}"
echo "PASS: native MCP default-closed gate (404) & enabled JSON-RPC initialize (200)"

# Removed ad surface: backend sponsor endpoints must all be 404.
for p in sponsors sponsors/logo/x panel/api/sponsors; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "${BASE}${p}")"
  case "${code}" in
    404) echo "PASS: /${p} -> 404" ;;
    *) fail "/${p} returned HTTP ${code}, expected 404" ;;
  esac
done
# Protected SPA routes serve the login form (HTTP 200 since v3.13.5, 401 in v3.13.0)
# for HTML clients and 404 for non-HTML requests; no /panel/sponsors route exists.
ps_json_code="$(curl -s -o /dev/null -w '%{http_code}' -H 'Accept: application/json' "${BASE}panel/sponsors")"
[[ "${ps_json_code}" == "404" ]] || fail "/panel/sponsors (non-HTML) returned HTTP ${ps_json_code}, expected 404"
ps_code="$(curl -s -o "${WORK}/panel-sponsors.html" -w '%{http_code}' "${BASE}panel/sponsors")"
case "${ps_code}" in
  401|404) ;;
  200)
    grep -q 'window\.X_UI_BASE_PATH=' "${WORK}/panel-sponsors.html" ||
      fail "/panel/sponsors returned HTTP 200 without embedded login page marker"
    if grep -q 'window\.X_UI_CUR_VER=' "${WORK}/panel-sponsors.html"; then
      fail "/panel/sponsors served authenticated SPA shell instead of login page"
    fi
    if grep -q -i -E 'sponsor|donate' "${WORK}/panel-sponsors.html"; then
      fail "/panel/sponsors login page contains sponsor/donate markup"
    fi
    ;;
  *) fail "/panel/sponsors returned HTTP ${ps_code}" ;;
esac
echo "PASS: /panel/sponsors -> ${ps_code} (non-HTML: ${ps_json_code})"

# The served SPA (and every asset it references) must carry no ad markup.
grep -o -E '(src|href)="[^"]+\.(js|css)"' "${WORK}/index.html" | cut -d'"' -f2 | sort -u > "${WORK}/assets"
[[ -s "${WORK}/assets" ]] || fail "no JS/CSS assets referenced by the served SPA"
while read -r a; do
  url="${a}"; [[ "${url}" == http* ]] || url="${BASE}${a#/}"
  curl -fsS "${url}" >> "${WORK}/served.txt" || fail "asset ${url} not served"
done < "${WORK}/assets"
cat "${WORK}/index.html" >> "${WORK}/served.txt"
if grep -o -i -E '.{0,40}(sponsor|donate)[^"]{0,40}' "${WORK}/served.txt" | grep -v -i -E 'adTag|sponsor(ed)? channel'; then
  fail "served UI still contains sponsor/donate markup"
fi
echo "PASS: served SPA ($(wc -l < "${WORK}/assets") entry assets) contains no sponsor/donate markup"

kill -0 "${PID}" 2>/dev/null || fail "x-ui crashed during the smoke test"
echo "PASS: runtime API route, MCP, auth & zero-ad smoke test (${ver})"
