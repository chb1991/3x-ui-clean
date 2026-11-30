#!/usr/bin/env python3
"""3X-UI panel API helper for E2E tests (stdlib only).

  xui_api.py seed     <base_url> <token> <cert> <key> <reality_priv>   create representative nodes
  xui_api.py snapshot <base_url> <token> <out.json>                    normalised inbound/client snapshot
  xui_api.py compare  <before.json> <after.json>                       fail on any node drift
  xui_api.py login    <base_url> <username> <password>                 browser login flow (CSRF + session)
  xui_api.py status   <url> <expected_http_status>                     assert an HTTP status code
"""
import http.cookiejar
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid


def req(url, token=None, data=None, headers=None, opener=None, method=None):
    h = dict(headers or {})
    if token:
        h["Authorization"] = "Bearer " + token
    body = None
    if data is not None:
        body = urllib.parse.urlencode(data).encode()
        h.setdefault("Content-Type", "application/x-www-form-urlencoded")
    r = urllib.request.Request(url, data=body, headers=h, method=method)
    o = opener or urllib.request.build_opener()
    try:
        with o.open(r, timeout=30) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")


def api_ok(status, body, what):
    if status != 200:
        sys.exit(f"FAIL {what}: HTTP {status}: {body[:400]}")
    j = json.loads(body)
    if not j.get("success"):
        sys.exit(f"FAIL {what}: {body[:600]}")
    return j.get("obj")


def tls_stream(cert, key, network="tcp", alpn=None):
    return {
        "network": network,
        "security": "tls",
        "tlsSettings": {
            "serverName": "e2e.example.com",
            "alpn": alpn or ["h2", "http/1.1"],
            "certificates": [{"certificateFile": cert, "keyFile": key}],
        },
    }


def seed(base, token, cert, key, reality_priv):
    u = lambda: str(uuid.uuid4())
    nodes = [
        dict(remark="e2e-vless-reality", protocol="vless", port=8443, listen="",
             settings={"clients": [{"id": u(), "email": "reality-user@e2e", "flow": "xtls-rprx-vision", "enable": True,
                                    "limitIp": 2, "totalGB": 107374182400, "expiryTime": 4102444800000, "subId": "subreality01"}],
                       "decryption": "none", "fallbacks": []},
             stream={"network": "tcp", "security": "reality",
                     "realitySettings": {"show": False, "xver": 0, "target": "www.microsoft.com:443",
                                         "serverNames": ["www.microsoft.com"], "privateKey": reality_priv,
                                         "shortIds": ["6ba85179e30d4fc2"], "fingerprint": "chrome"},
                     "tcpSettings": {"header": {"type": "none"}}}),
        dict(remark="e2e-vmess-ws-cloudflare-local", protocol="vmess", port=10001, listen="127.0.0.1",
             settings={"clients": [{"id": u(), "email": "cf-tunnel-user@e2e", "enable": True, "subId": "subcftunnel1"}]},
             stream={"network": "ws", "security": "none", "wsSettings": {"path": "/cf-ws", "host": "cf.e2e.example.com"}}),
        dict(remark="e2e-trojan-tls-cert", protocol="trojan", port=8444, listen="",
             settings={"clients": [{"password": "trojan-e2e-password-1", "email": "trojan-user@e2e", "enable": True}],
                       "fallbacks": []},
             stream=tls_stream(cert, key)),
        dict(remark="e2e-hysteria2", protocol="hysteria", port=8445, listen="",
             settings={"version": 2, "clients": [{"auth": "hy2-e2e-auth-secret", "email": "hy2-user@e2e", "enable": True}]},
             stream={"network": "hysteria", "security": "tls",
                     "tlsSettings": {"serverName": "e2e.example.com", "alpn": ["h3"],
                                     "certificates": [{"certificateFile": cert, "keyFile": key}]},
                     "hysteriaSettings": {"version": 2}}),
        dict(remark="e2e-shadowsocks-2022", protocol="shadowsocks", port=8446, listen="",
             settings={"method": "2022-blake3-aes-128-gcm", "password": "8JCsPssfgS8tiRwiMlhARg==",
                       "network": "tcp,udp", "clients": [], "ivCheck": False},
             stream={"network": "tcp", "security": "none"}),
        dict(remark="e2e-tuic", protocol="tuic", port=8447, listen="",
             settings={"server": {"certificate": cert, "private_key": key, "congestion_control": "bbr",
                                  "alpn": ["h3"], "udp_relay_mode": "native", "zero_rtt_handshake": False,
                                  "log_level": "info", "max_idle_time": 15, "authentication_timeout": 3,
                                  "max_udp_relay_packet_size": 1500, "sni": "e2e.example.com"},
                       "clients": [{"id": u(), "password": "tuic-e2e-password", "email": "tuic-user@e2e", "enable": True}]},
             stream={}),
    ]
    for n in nodes:
        form = {"remark": n["remark"], "protocol": n["protocol"], "port": str(n["port"]), "listen": n["listen"],
                "enable": "true", "expiryTime": "0", "total": "0",
                "settings": json.dumps(n["settings"]), "streamSettings": json.dumps(n["stream"]),
                "sniffing": json.dumps({"enabled": True, "destOverride": ["http", "tls", "quic"]})}
        st, body = req(base + "panel/api/inbounds/add", token, form)
        obj = api_ok(st, body, "add " + n["remark"])
        print(f"seeded {n['remark']} id={obj.get('id') if isinstance(obj, dict) else '?'}")


def _clients(settings):
    out = []
    for c in (settings or {}).get("clients") or []:
        out.append({k: c.get(k) for k in ("id", "email", "password", "auth", "flow", "subId", "limitIp", "totalGB",
                                          "expiryTime", "enable") if c.get(k) not in (None, "")})
    return sorted(out, key=lambda c: c.get("email", ""))


def _as_dict(v):
    if isinstance(v, dict):
        return v
    return json.loads(v or "{}")


def snapshot(base, token, out):
    st, body = req(base + "panel/api/inbounds/list", token)
    items = api_ok(st, body, "inbounds/list") or []
    snap = []
    for ib in items:
        settings = _as_dict(ib.get("settings"))
        stream = _as_dict(ib.get("streamSettings"))
        sec = {}
        for k in ("realitySettings", "tlsSettings"):
            if k in stream:
                s = stream[k]
                sec[k] = {kk: s.get(kk) for kk in ("privateKey", "shortIds", "serverNames", "target", "serverName")
                          if kk in s}
                if "certificates" in s:
                    sec[k]["certificates"] = [{"certificateFile": c.get("certificateFile"), "keyFile": c.get("keyFile")}
                                              for c in s["certificates"]]
        snap.append({
            "id": ib.get("id"), "remark": ib.get("remark"), "protocol": ib.get("protocol"), "port": ib.get("port"),
            "listen": ib.get("listen"), "tag": ib.get("tag"), "enable": ib.get("enable"),
            "network": stream.get("network"), "security": stream.get("security"),
            "ws": stream.get("wsSettings", {}).get("path") if stream.get("wsSettings") else None,
            "secrets": sec,
            "ssMethod": settings.get("method"), "ssPassword": settings.get("password"),
            "tuicCert": (settings.get("server") or {}).get("certificate"),
            "clients": _clients(settings),
        })
    snap.sort(key=lambda x: x["id"])
    with open(out, "w") as f:
        json.dump(snap, f, indent=1, sort_keys=True)
    print(f"snapshot: {len(snap)} inbounds, {sum(len(s['clients']) for s in snap)} clients -> {out}")


def compare(a, b):
    A, B = json.load(open(a)), json.load(open(b))
    if A != B:
        import difflib
        d = difflib.unified_diff(json.dumps(A, indent=1, sort_keys=True).splitlines(),
                                 json.dumps(B, indent=1, sort_keys=True).splitlines(), a, b, lineterm="")
        print("\n".join(d))
        sys.exit("FAIL: node configuration drift detected")
    if len(A) < 6:
        sys.exit(f"FAIL: expected >= 6 seeded inbounds, snapshot has {len(A)}")
    print(f"PASS: {len(A)} inbounds / {sum(len(x['clients']) for x in A)} clients identical")


def login(base, user, pw):
    jar = http.cookiejar.CookieJar()
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    st, body = req(base + "csrf-token", opener=op)
    tok = api_ok(st, body, "csrf-token")
    st, body = req(base + "login", data={"username": user, "password": pw},
                   headers={"X-CSRF-Token": tok}, opener=op)
    api_ok(st, body, "login")
    st, body = req(base + "panel/api/server/status", opener=op)
    api_ok(st, body, "session server/status")
    # Unsafe request without CSRF header must be rejected even with a valid session.
    st, body = req(base + "logout", data={}, opener=op)
    if st == 200 and '"success":true' in body:
        sys.exit("FAIL: logout without CSRF token was accepted")
    print("PASS: login + CSRF + session API")


def status(url, expected):
    st, _ = req(url)
    if st != int(expected):
        sys.exit(f"FAIL: GET {url} -> {st}, expected {expected}")
    print(f"PASS: GET {url} -> {st}")


if __name__ == "__main__":
    cmd, args = sys.argv[1], sys.argv[2:]
    {"seed": seed, "snapshot": snapshot, "compare": compare, "login": login, "status": status}[cmd](*args)
