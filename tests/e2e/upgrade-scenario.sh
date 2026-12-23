#!/usr/bin/env bash
# ==============================================================================
# 3X-UI Clean — E2E install / upgrade / rollback scenario (REAL systemd, Debian).
#
# Runs ONLY inside the ephemeral container started by tests/run-e2e.sh. It
# refuses to run on a host that already has 3X-UI data. Never point this at a
# production VPS.
#
#   upgrade-scenario.sh upgrade <old-offline-bundle> <new-offline-bundle> <old-ver> <new-ver> <xray-ver>
#       1. fresh-install the OLD clean release, configure local-only listen
#          (Cloudflare Tunnel style), custom webBasePath, API token, TLS certs and
#          six representative nodes (VLESS-REALITY, VMess-WS on 127.0.0.1, Trojan-TLS,
#          Hysteria2, Shadowsocks-2022, TUIC)
#       2. upgrade with a SABOTAGED new build whose service cannot start, after it
#          has already migrated the DB -> update.sh must auto-roll back to the
#          byte-identical old binary + database
#       3. real upgrade OLD -> NEW via the offline installer (existing-DB path)
#          -> settings, API token, nodes, certs, systemd drop-ins preserved;
#          DB migrated & intact; zero ad endpoints; clean update source
#       4. manual `x-ui rollback` back to OLD -> restored and healthy
#
#   upgrade-scenario.sh fresh <new-offline-bundle> <new-ver> <xray-ver>
#       fresh install of the NEW release, bundled Xray-core version check, panel
#       starts, ad endpoints absent.
# ==============================================================================
set -Eeuo pipefail

[[ -f /.dockerenv || "${container:-}" == docker ]] || { echo "Refusing: not inside the ephemeral test container" >&2; exit 1; }
[[ "$(cat /proc/1/comm)" == "systemd" ]] || { echo "Refusing: PID 1 is not systemd" >&2; exit 1; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API="python3 ${HERE}/xui_api.py"
CLEAN_REPO="${CLEAN_REPO:-chb1991/3x-ui-clean}"
PORT=2053
LISTEN=127.0.0.1
WBP=e2e-base
BASE="http://${LISTEN}:${PORT}/${WBP}/"
USER_=e2eadmin
PASS='E2e-Passw0rd-42'
ART=/var/tmp/e2e-artifacts
mkdir -p "${ART}"

step() { printf '\n\033[1;34m==== %s ====\033[0m\n' "$*"; }
pass() { printf '\033[0;32mPASS\033[0m %s\n' "$*"; }
fail() { printf '\033[0;31mFAIL\033[0m %s\n' "$*" >&2; journalctl -u x-ui --no-pager -n 80 >&2 || true; exit 1; }

arch() {
    case "$(uname -m)" in x86_64) echo amd64 ;; aarch64) echo arm64 ;; *) uname -m ;; esac
}
ARCH="$(arch)"

wait_panel() {
    local i
    for i in $(seq 1 60); do
        if systemctl is-active --quiet x-ui && ss -H -ltn | awk -v s="${LISTEN}:${PORT}" '$4==s{f=1} END{exit !f}'; then
            return 0
        fi
        sleep 1
    done
    fail "panel did not become active on ${LISTEN}:${PORT}"
}

wait_nodes() {
    local i
    for i in $(seq 1 60); do
        if ss -H -ltn | grep -q ':8443 ' && ss -H -ltn | grep -q ':8444 ' && ss -H -ltn | grep -q '127.0.0.1:10001 ' &&
           ss -H -ltn | grep -q ':8446 ' && ss -H -lun | grep -q ':8445 '; then
            pass "Xray serving REALITY:8443 Trojan:8444 VMess-WS:127.0.0.1:10001 SS2022:8446 Hysteria2:8445/udp"
            return 0
        fi
        sleep 1
    done
    ss -H -ltnu >&2
    fail "Xray-managed node listeners did not come up"
}

assert_no_ads() {
    $API status "${BASE}sponsors" 404
    $API status "${BASE}sponsors/logo/acme.png" 404
    $API status "${BASE}" 200
    if grep -a -q -i -E 'MHSanaei/sponsors|donate\.sanaei\.dev|SponsorSlot' /usr/local/x-ui/x-ui; then
        fail "installed binary still embeds sponsor/donate code"
    fi
    pass "no sponsor endpoints, sponsor feed or donate link in the running panel"
}

assert_clean_update_source() {
    grep -a -q "api.github.com/repos/${CLEAN_REPO}/releases" /usr/local/x-ui/x-ui || fail "panel self-update not pointing to ${CLEAN_REPO}"
    grep -a -q "raw.githubusercontent.com/${CLEAN_REPO}/main/update.sh" /usr/local/x-ui/x-ui || fail "panel updater script not from ${CLEAN_REPO}"
    if grep -a -q -E 'api\.github\.com/repos/MHSanaei/3x-ui|raw\.githubusercontent\.com/MHSanaei/3x-ui' /usr/local/x-ui/x-ui; then
        fail "panel binary still updates from MHSanaei/3x-ui"
    fi
    if grep -n -i -E '(raw\.githubusercontent\.com|api\.github\.com/repos|github\.com)/mhsanaei/3x-ui' /usr/bin/x-ui; then
        fail "x-ui CLI still updates from MHSanaei/3x-ui"
    fi
    grep -q "${CLEAN_REPO}" /usr/bin/x-ui || fail "x-ui CLI does not reference ${CLEAN_REPO}"
    grep -q '"backup")' /usr/bin/x-ui && grep -q '"rollback")' /usr/bin/x-ui || fail "x-ui CLI lacks backup/rollback"
    pass "panel + CLI self-update source is ${CLEAN_REPO}; backup/rollback subcommands present"
}

db_snapshot() { # <out.json>
    python3 - "$1" <<'PY'
import json, sqlite3, sys
db = sqlite3.connect("file:/etc/x-ui/x-ui.db?mode=ro", uri=True, timeout=15)
tables = [r[0] for r in db.execute("select name from sqlite_master where type='table' and name not like 'sqlite_%' order by 1")]
out = {"integrity": db.execute("pragma integrity_check").fetchone()[0], "tables": {}, "settings": {}}
for t in tables:
    cols = [r[1] for r in db.execute(f'pragma table_info("{t}")')]
    out["tables"][t] = {"rows": db.execute(f'select count(*) from "{t}"').fetchone()[0], "cols": cols}
if "settings" in tables:
    out["settings"] = {k: v for k, v in db.execute("select key, value from settings")}
json.dump(out, open(sys.argv[1], "w"), indent=1, sort_keys=True)
print(f"db snapshot: {len(tables)} tables, integrity={out['integrity']}")
PY
}

db_compare_migrated() { # <before.json> <after.json>
    python3 - "$1" "$2" <<'PY'
import json, sys
a, b = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
errs = []
if b["integrity"] != "ok": errs.append("integrity_check=" + b["integrity"])
for t, meta in a["tables"].items():
    if t not in b["tables"]:
        errs.append(f"table dropped: {t}"); continue
    lost = set(meta["cols"]) - set(b["tables"][t]["cols"])
    if lost: errs.append(f"{t}: columns dropped {sorted(lost)}")
    if b["tables"][t]["rows"] < meta["rows"]:
        errs.append(f"{t}: rows {meta['rows']} -> {b['tables'][t]['rows']}")
for t in ("inbounds", "clients", "client_inbounds", "api_tokens", "users"):
    if t in a["tables"] and a["tables"][t]["rows"] != b["tables"].get(t, {}).get("rows"):
        errs.append(f"{t}: row count changed {a['tables'][t]['rows']} -> {b['tables'].get(t, {}).get('rows')}")
changed = {k: (v, b["settings"].get(k)) for k, v in a["settings"].items() if b["settings"].get(k) != v}
critical = {"webPort", "webListen", "webBasePath", "webCertFile", "webKeyFile", "subPort", "subPath"}
for k, (old, new) in changed.items():
    if k in critical: errs.append(f"setting {k} changed {old!r} -> {new!r}")
    elif k == "secret":
        # Upstream v3.12.0 commit 4167597a rotates the cookie-signing secret once
        # from older releases to a fresh crypto/rand key; ensure it is valid.
        if not new or len(new) < 32: errs.append(f"rotated session secret invalid: {new!r}")
        else: print("note: session cookie secret rotated by upstream security migration (4167597a)")
    else: print(f"note: setting {k} normalised by migration")
new_tables = sorted(set(b["tables"]) - set(a["tables"]))
new_cols = {t: sorted(set(b["tables"][t]["cols"]) - set(a["tables"][t]["cols"])) for t in a["tables"] if t in b["tables"]}
print("new tables:", new_tables or "none")
print("new columns:", {t: c for t, c in new_cols.items() if c} or "none")
if errs:
    print("\n".join("FAIL " + e for e in errs)); sys.exit(1)
print("PASS: database migrated without data loss (tables/columns/rows/critical settings preserved)")
PY
}

db_compare_rollback() { # <before.json> <after.json>: schema must be the pre-upgrade one, data preserved
    python3 - "$1" "$2" <<'PY'
import json, sys
a, b = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
errs = []
if b["integrity"] != "ok": errs.append("integrity_check=" + b["integrity"])
if set(a["tables"]) != set(b["tables"]): errs.append(f"table set differs: +{sorted(set(b['tables'])-set(a['tables']))} -{sorted(set(a['tables'])-set(b['tables']))}")
for t in a["tables"]:
    if t in b["tables"] and a["tables"][t]["cols"] != b["tables"][t]["cols"]: errs.append(f"{t}: columns differ (migrated schema not rolled back)")
for t in ("inbounds", "clients", "client_inbounds", "api_tokens", "users"):
    if t in a["tables"] and a["tables"][t]["rows"] != b["tables"].get(t, {}).get("rows"): errs.append(f"{t}: rows differ")
if a["settings"] != b["settings"]: errs.append("settings table differs")
if errs: print("\n".join("FAIL " + e for e in errs)); sys.exit(1)
print("PASS: database restored to the exact pre-upgrade schema with all data")
PY
}

files_snapshot() { # <out>
    { sha256sum /root/cert/e2e/fullchain.pem /root/cert/e2e/privkey.pem
      sha256sum /etc/systemd/system/x-ui.service
      find /etc/systemd/system/x-ui.service.d -type f -exec sha256sum {} + | sort
      [[ -f /etc/default/x-ui ]] && sha256sum /etc/default/x-ui || true; } > "$1"
}

make_certs() {
    mkdir -p /root/cert/e2e
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 \
        -subj "/CN=e2e.example.com" -addext "subjectAltName=DNS:e2e.example.com" \
        -keyout /root/cert/e2e/privkey.pem -out /root/cert/e2e/fullchain.pem >/dev/null 2>&1
    chmod 600 /root/cert/e2e/privkey.pem
}

bundle_dir() { # <bundle> <dest> -> prints extracted offline dir
    mkdir -p "$2"; tar -C "$2" -xzf "$1"; printf '%s/3x-ui-clean-offline' "$2"
}

case "${1:-}" in
# ------------------------------------------------------------------------------
fresh)
    NEW_BUNDLE="$2" NEW_VER="$3" XRAY_VER="$4"
    test ! -e /etc/x-ui/x-ui.db || fail "pre-existing x-ui data"
    step "Fresh install ${NEW_VER} on $(. /etc/os-release; echo "${PRETTY_NAME}") ${ARCH}"
    NEWD="$(bundle_dir "${NEW_BUNDLE}" /root/new)"
    XUI_PANEL_PORT=${PORT} bash "${NEWD}/scripts/install.sh" --offline "${NEW_BUNDLE}" -y | tee "${ART}/fresh-install.log"
    grep -q 'Generated Username' "${ART}/fresh-install.log" || fail "installer did not generate unique credentials"
    systemctl is-enabled --quiet x-ui || fail "x-ui not enabled"
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${NEW_VER}" ]] || fail "installed version $(/usr/local/x-ui/x-ui -v) != ${NEW_VER}"
    xv="$(/usr/local/x-ui/bin/xray-linux-${ARCH} version | awk 'NR==1{print $2}')"
    [[ "v${xv}" == "${XRAY_VER}" ]] || fail "bundled Xray-core v${xv} != upstream pin ${XRAY_VER}"
    pass "bundled Xray-core v${xv} matches upstream ${NEW_VER} pin"
    /usr/local/x-ui/x-ui setting -webBasePath "${WBP}" -listenIP "${LISTEN}" >/dev/null
    systemctl restart x-ui; wait_panel
    pass "x-ui ${NEW_VER} active on ${LISTEN}:${PORT} (local-only listener)"
    assert_no_ads
    assert_clean_update_source
    systemctl is-active --quiet x-ui || fail "service inactive"
    echo "FRESH-INSTALL SCENARIO PASSED"
    ;;
# ------------------------------------------------------------------------------
upgrade)
    OLD_BUNDLE="$2" NEW_BUNDLE="$3" OLD_VER="$4" NEW_VER="$5"
    test ! -e /etc/x-ui/x-ui.db || fail "pre-existing x-ui data"

    step "1. Install ${OLD_VER} ($(. /etc/os-release; echo "${PRETTY_NAME}"), ${ARCH})"
    OLDD="$(bundle_dir "${OLD_BUNDLE}" /root/old)"
    XUI_PANEL_PORT=${PORT} bash "${OLDD}/scripts/install.sh" --offline "${OLD_BUNDLE}" -y > "${ART}/old-install.log" 2>&1 ||
        { cat "${ART}/old-install.log"; fail "old install failed"; }
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${OLD_VER}" ]] || fail "old version mismatch"
    /usr/local/x-ui/x-ui setting -username "${USER_}" -password "${PASS}" -webBasePath "${WBP}" -listenIP "${LISTEN}" >/dev/null
    TOKEN="$(/usr/local/x-ui/x-ui setting -getApiToken true | awk '/^apiToken:/{print $2}')"
    [[ -n "${TOKEN}" ]] || fail "could not mint API token"
    systemctl restart x-ui; wait_panel
    make_certs
    REALITY_PRIV="$(/usr/local/x-ui/bin/xray-linux-${ARCH} x25519 | awk -F': *' 'tolower($1) ~ /private/ {print $2; exit}')"
    [[ -n "${REALITY_PRIV}" ]] || fail "xray x25519 failed"
    $API seed "${BASE}" "${TOKEN}" /root/cert/e2e/fullchain.pem /root/cert/e2e/privkey.pem "${REALITY_PRIV}"
    systemctl restart x-ui; wait_panel; wait_nodes
    $API login "${BASE}" "${USER_}" "${PASS}"
    $API snapshot "${BASE}" "${TOKEN}" "${ART}/nodes-old.json"
    systemctl stop x-ui; db_snapshot "${ART}/db-old.json"; systemctl start x-ui; wait_panel
    files_snapshot "${ART}/files-old.txt"
    OLD_BIN_SHA="$(sha256sum /usr/local/x-ui/x-ui | awk '{print $1}')"
    OLD_XRAY_SHA="$(sha256sum /usr/local/x-ui/bin/xray-linux-${ARCH} | awk '{print $1}')"

    step "2. Sabotaged ${NEW_VER} upgrade (DB migrated, service cannot start) -> automatic rollback"
    NEWD="$(bundle_dir "${NEW_BUNDLE}" /root/new)"
    SAB=/root/sab; rm -rf "${SAB}"; mkdir -p "${SAB}/app"
    tar -C "${SAB}/app" -xzf "${NEWD}/x-ui-linux-${ARCH}.tar.gz"
    mv "${SAB}/app/x-ui/x-ui" "${SAB}/app/x-ui/bin/x-ui.real"
    cat > "${SAB}/app/x-ui/x-ui" <<'SH'
#!/bin/sh
# E2E sabotage: real binary for -v / setting / migrate (so the live DB IS migrated), but never serves.
d="$(dirname "$(readlink -f "$0")")"
case "${1:-}" in -v|setting|migrate) exec "$d/bin/x-ui.real" "$@" ;; esac
echo "E2E sabotage: refusing to start" >&2
exit 1
SH
    chmod +x "${SAB}/app/x-ui/x-ui"
    cp -a "${NEWD}" "${SAB}/3x-ui-clean-offline"
    tar -C "${SAB}/app" -czf "${SAB}/3x-ui-clean-offline/x-ui-linux-${ARCH}.tar.gz" x-ui
    (cd "${SAB}/3x-ui-clean-offline" && sha256sum "x-ui-linux-${ARCH}.tar.gz" > "x-ui-linux-${ARCH}.tar.gz.sha256")
    tar -C "${SAB}" -czf "${SAB}/sabotaged.tar.gz" 3x-ui-clean-offline
    (cd "${SAB}" && sha256sum sabotaged.tar.gz > sabotaged.tar.gz.sha256)
    set +e
    bash "${SAB}/3x-ui-clean-offline/update.sh" --offline "${SAB}/sabotaged.tar.gz" -y > "${ART}/sabotaged-update.log" 2>&1
    rc=$?
    set -e
    tail -25 "${ART}/sabotaged-update.log"
    (( rc != 0 )) || fail "sabotaged upgrade reported success"
    grep -q 'AUTO-ROLLBACK' "${ART}/sabotaged-update.log" || fail "automatic rollback was not triggered"
    wait_panel
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${OLD_VER}" ]] || fail "version after rollback: $(/usr/local/x-ui/x-ui -v)"
    [[ "$(sha256sum /usr/local/x-ui/x-ui | awk '{print $1}')" == "${OLD_BIN_SHA}" ]] || fail "old binary not byte-identical after rollback"
    [[ ! -e /usr/local/x-ui/bin/x-ui.real ]] || fail "failed-upgrade files left behind after rollback"
    wait_nodes
    $API snapshot "${BASE}" "${TOKEN}" "${ART}/nodes-after-rollback.json"
    $API compare "${ART}/nodes-old.json" "${ART}/nodes-after-rollback.json"
    systemctl stop x-ui; db_snapshot "${ART}/db-after-rollback.json"; systemctl start x-ui; wait_panel
    db_compare_rollback "${ART}/db-old.json" "${ART}/db-after-rollback.json"
    files_snapshot "${ART}/files-after-rollback.txt"; diff "${ART}/files-old.txt" "${ART}/files-after-rollback.txt" || fail "certs/unit/drop-ins changed by rollback"
    pass "failed upgrade rolled back automatically: binary, DB (pre-migration schema), nodes, certs, units identical"

    step "3. Real upgrade ${OLD_VER} -> ${NEW_VER} via offline installer (existing-DB path)"
    bash "${NEWD}/scripts/install.sh" --offline "${NEW_BUNDLE}" -y > "${ART}/upgrade.log" 2>&1 ||
        { tail -60 "${ART}/upgrade.log"; fail "upgrade failed"; }
    tail -12 "${ART}/upgrade.log"
    grep -q 'Safe In-Place Upgrade Mode' "${ART}/upgrade.log" || fail "installer did not take the existing-DB upgrade path"
    wait_panel
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${NEW_VER}" ]] || fail "version after upgrade: $(/usr/local/x-ui/x-ui -v)"
    pass "x-ui ${NEW_VER} active, still bound only to ${LISTEN}:${PORT} with webBasePath /${WBP}/"
    if ss -H -ltn | awk -v p=":${PORT}" '$4 ~ p"$" && $4 !~ /^127\.0\.0\.1:/ {f=1} END{exit !f}'; then fail "panel now listens beyond 127.0.0.1"; fi
    [[ "$(sha256sum /usr/local/x-ui/bin/xray-linux-${ARCH} | awk '{print $1}')" == "${OLD_XRAY_SHA}" ]] ||
        fail "running Xray-core replaced although XUI_UPGRADE_RUNTIME_DEPS was not requested"
    wait_nodes
    $API snapshot "${BASE}" "${TOKEN}" "${ART}/nodes-new.json"
    $API compare "${ART}/nodes-old.json" "${ART}/nodes-new.json"
    pass "pre-existing API token still valid after upgrade"
    $API login "${BASE}" "${USER_}" "${PASS}"
    systemctl stop x-ui; db_snapshot "${ART}/db-new.json"; systemctl start x-ui; wait_panel
    db_compare_migrated "${ART}/db-old.json" "${ART}/db-new.json"
    # v3.13 holds an exclusive maintenance lease while the panel is running.
    systemctl stop x-ui
    /usr/local/x-ui/x-ui migrate >/dev/null || fail "repeat migration failed"
    pass "x-ui migrate is idempotent on the migrated DB"
    systemctl start x-ui; wait_panel
    files_snapshot "${ART}/files-new.txt"; diff "${ART}/files-old.txt" "${ART}/files-new.txt" || fail "certs/unit/drop-ins changed by upgrade"
    pass "TLS certificates, systemd unit and sandbox drop-ins untouched"
    ls /var/backups/x-ui/*pre-upgrade.tar.gz >/dev/null || fail "no pre-upgrade backup"
    assert_no_ads
    assert_clean_update_source

    step "4. Manual rollback (x-ui rollback) ${NEW_VER} -> ${OLD_VER}"
    x-ui rollback --auto /var/backups/x-ui/latest.tar.gz --no-lock > "${ART}/manual-rollback.log" 2>&1 ||
        { tail -40 "${ART}/manual-rollback.log"; fail "manual rollback failed"; }
    wait_panel
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${OLD_VER}" ]] || fail "manual rollback did not restore ${OLD_VER}"
    wait_nodes
    $API snapshot "${BASE}" "${TOKEN}" "${ART}/nodes-manual-rollback.json"
    $API compare "${ART}/nodes-old.json" "${ART}/nodes-manual-rollback.json"
    pass "manual rollback restored ${OLD_VER} with all nodes"
    step "5. Upgrade again with bundled runtime dependencies, then roll back"
    XUI_UPGRADE_RUNTIME_DEPS=1 bash "${NEWD}/scripts/install.sh" --offline "${NEW_BUNDLE}" -y > "${ART}/runtime-upgrade.log" 2>&1 ||
        { tail -60 "${ART}/runtime-upgrade.log"; fail "runtime upgrade failed"; }
    wait_panel
    wait_nodes
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${NEW_VER}" ]] || fail "runtime upgrade panel version mismatch"
    xv="$(/usr/local/x-ui/bin/xray-linux-${ARCH} version | awk 'NR==1{print $2}')"
    [[ "v${xv}" == "$6" ]] || fail "runtime upgrade Xray version mismatch"
    $API snapshot "${BASE}" "${TOKEN}" "${ART}/nodes-runtime.json"
    $API compare "${ART}/nodes-old.json" "${ART}/nodes-runtime.json"
    x-ui rollback --auto /var/backups/x-ui/latest.tar.gz --no-lock > "${ART}/runtime-rollback.log" 2>&1 ||
        { tail -40 "${ART}/runtime-rollback.log"; fail "runtime rollback failed"; }
    wait_panel
    wait_nodes
    [[ "$(sha256sum /usr/local/x-ui/bin/xray-linux-${ARCH} | awk '{print $1}')" == "${OLD_XRAY_SHA}" ]] ||
        fail "runtime rollback did not restore the original Xray binary"
    [[ "$(/usr/local/x-ui/x-ui -v)" == "${OLD_VER}" ]] || fail "runtime rollback panel version mismatch"
    echo "UPGRADE SCENARIO PASSED"
    ;;
*)
    echo "usage: $0 {upgrade <old-bundle> <new-bundle> <old-ver> <new-ver> <xray-ver> | fresh <new-bundle> <new-ver> <xray-ver>}" >&2
    exit 2
    ;;
esac
