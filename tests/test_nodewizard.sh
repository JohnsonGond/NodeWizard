#!/usr/bin/env bash
# Automated test suite for NodeWizard (runs without root or network side effects)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/nodewizard.sh"

# 0. Verify build output matches src/ and passes bash syntax check
"${ROOT_DIR}/scripts/build.sh" --check
bash -n "$SCRIPT"
echo "PASS: build consistency & bash -n syntax check"

# Load functions without running main "$@"
# shellcheck disable=SC1090
source <(sed '$d' "$SCRIPT")

# 1. Secure temp directory
init_tmp_dir
[[ -d "$NW_TMP_DIR" ]]
perm=$(stat -c '%a' "$NW_TMP_DIR")
[[ "$perm" == "700" ]] || { echo "FAIL: tmp dir perm=$perm"; exit 1; }
echo "PASS: init_tmp_dir (perm=$perm)"

# 2. Persistent state file (0600)
STATE_DIR="${NW_TMP_DIR}/state_test"
STATE_FILE="${STATE_DIR}/state.json"
state_set "domain_dir" "us1.example.com"
state_set "domain_rly" "us1-rly.example.com"
state_set "node_alias" "🇺🇸 LA 专属"
state_set "dialer_proxy_name" "香港IEPL-01"
state_set "xray_port" "8443"
[[ "$(state_get domain_dir)" == "us1.example.com" ]]
[[ "$(state_get node_alias)" == "🇺🇸 LA 专属" ]]
[[ "$(state_get dialer_proxy_name)" == "香港IEPL-01" ]]
[[ "$(state_get missing fallback)" == "fallback" ]]
sperm=$(stat -c '%a' "$STATE_FILE")
[[ "$sperm" == "600" ]] || { echo "FAIL: state file perm=$sperm"; exit 1; }
echo "PASS: state_set / state_get (perm=$sperm)"

# 3. URL encoding
enc=$(url_encode "🇧🇷 São Paulo & #1")
[[ "$enc" != *" "* && "$enc" != *"&"* && "$enc" != *"#"* ]]
echo "PASS: url_encode -> $enc"

# 4. IPv4 validation
is_valid_ipv4 "1.2.3.4"
is_valid_ipv4 "255.255.255.0"
! is_valid_ipv4 "999.1.1.1"
! is_valid_ipv4 "<html>502 Bad Gateway</html>"
! is_valid_ipv4 ""
echo "PASS: is_valid_ipv4"

# 5. Xray PQC enforcement boundary (v26.9.8)
get_installed_xray_ver() { echo "26.7.28"; }
! is_xray_pqc_enforced
get_installed_xray_ver() { echo "26.9.7"; }
! is_xray_pqc_enforced
get_installed_xray_ver() { echo "26.9.8"; }
is_xray_pqc_enforced
get_installed_xray_ver() { echo "26.11.9"; }
is_xray_pqc_enforced
get_installed_xray_ver() { echo "27.0.1"; }
is_xray_pqc_enforced
echo "PASS: is_xray_pqc_enforced"

# 6. SSH public key validation
ssh-keygen -t ed25519 -N "" -f "${NW_TMP_DIR}/testkey" -C "test@nw" >/dev/null 2>&1
pub=$(cat "${NW_TMP_DIR}/testkey.pub")
priv=$(cat "${NW_TMP_DIR}/testkey")
res=$(validate_ssh_pubkey "$pub")
[[ "$res" == "$pub" ]]
! validate_ssh_pubkey "not a valid key"
! validate_ssh_pubkey "$priv"
mixed=$(printf 'garbage line\n%s\nssh-ed25519 AAAA_BROKEN\n' "$pub")
res_mixed=$(validate_ssh_pubkey "$mixed")
[[ "$res_mixed" == "$pub" ]]
echo "PASS: validate_ssh_pubkey"

# 7. Pure-jq build_xray_config_json across all 8 (IPv6 strategy x WARP) permutations
for strat in 1 2 3 4; do
    for has_warp in true false; do
        out_cfg="${NW_TMP_DIR}/cfg_${strat}_${has_warp}.json"
        dns_qs="UseIPv4"
        freedom_ds="UseIPv4"
        warp_ds="ForceIPv4"
        [[ "$strat" == "3" ]] && dns_qs="UseIP" && warp_ds="ForceIP"
        [[ "$strat" == "4" ]] && dns_qs="UseIP" && freedom_ds="UseIP"

        build_xray_config_json \
            "$out_cfg" "none" "$dns_qs" "8443" "11111111-1111-1111-1111-111111111111" \
            "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
            "$freedom_ds" "$has_warp" "wpriv" "172.16.0.2/32" "2606:4700:110::2/128" \
            "wpub" "162.159.193.1:500" "[1,2,3]" "$warp_ds" "$strat"

        jq empty "$out_cfg"

        python3 - "$out_cfg" "$strat" "$has_warp" <<'PYCHK'
import sys, json
cfg = json.load(open(sys.argv[1]))
strat = sys.argv[2]
has_warp = sys.argv[3] == "true"

assert cfg["log"]["access"] == "none"
assert cfg["inbounds"][0]["port"] == 8443
assert cfg["inbounds"][0]["tag"] == "vless-reality-in"
sids = cfg["inbounds"][0]["streamSettings"]["realitySettings"]["shortIds"]
assert sids == ["0123456789abcdef"], f"Unexpected shortIds: {sids}"

out_tags = [o["tag"] for o in cfg["outbounds"]]
if has_warp:
    assert "warp" in out_tags
    w = next(o for o in cfg["outbounds"] if o["tag"] == "warp")
    assert w["settings"]["peers"][0]["endpoint"] == "162.159.193.1:500"
    if strat == "3":
        assert len(w["settings"]["address"]) == 2
    else:
        assert len(w["settings"]["address"]) == 1
else:
    assert "warp" not in out_tags

rules = cfg["routing"]["rules"]
all_domains = [d for r in rules for d in r.get("domain", [])]
assert "domain:gstatic.com" not in all_domains
assert "domain:googleusercontent.com" not in all_domains

idx_geo = next(i for i, r in enumerate(rules) if "domain:geolocation.googleapis.com" in r.get("domain", []))
idx_priv = next(i for i, r in enumerate(rules) if "geoip:private" in r.get("ip", []))
idx_bt = next(i for i, r in enumerate(rules) if "bittorrent" in r.get("protocol", []))
v6_indices = [i for i, r in enumerate(rules) if "::/0" in r.get("ip", [])]
if strat in ("1", "2", "3"):
    assert len(v6_indices) == 1
    idx_v6 = v6_indices[0]
    assert idx_geo < idx_v6 and idx_priv < idx_v6 and idx_bt < idx_v6
    expected_tag = "warp" if (strat == "3" and has_warp) else "block"
    assert rules[idx_v6]["outboundTag"] == expected_tag
else:
    assert len(v6_indices) == 0
PYCHK
    done
done
echo "PASS: build_xray_config_json (all 8 IPv6 x WARP permutations)"

# 8. Client config rendering with persisted alias & dialer-proxy
get_installed_xray_ver() { echo "26.7.28"; }
out_classic=$(render_client_configs "8443" "uuid-123" "www.popsci.com" "www.popsci.com:443" "pub-xyz" "abcdef12" "us1.example.com" "us1-rly.example.com" "Test Header" "false" "false")
echo "$out_classic" | grep -q 'name: "🇺🇸 LA 专属 \[直连\]"'
echo "$out_classic" | grep -q 'dialer-proxy: "香港IEPL-01"'
echo "$out_classic" | grep -q "port: 8443"
! echo "$out_classic" | grep -q "support-x25519mlkem768"

get_installed_xray_ver() { echo "26.11.9"; }
out_pqc=$(render_client_configs "443" "uuid-123" "www.popsci.com" "www.popsci.com:443" "pub-xyz" "abcdef12" "us1.example.com" "us1-rly.example.com" "Test Header" "true" "false")
echo "$out_pqc" | grep -q "support-x25519mlkem768: true"
echo "$out_pqc" | grep -q "support-x25519mlkem768=true"
echo "PASS: render_client_configs (classic & PQC + persisted alias/dialer)"

# 9. verify_script_sha256 logic (match=0, mismatch=1, unavailable=2)
real_hash=$(sha256sum "$SCRIPT" | awk '{print $1}')
curl() { echo "${real_hash}  nodewizard.sh"; }
verify_script_sha256 "$SCRIPT"
curl() { echo "0000000000000000000000000000000000000000000000000000000000000000  nodewizard.sh"; }
rc=0; verify_script_sha256 "$SCRIPT" || rc=$?
[[ "$rc" -eq 1 ]]
curl() { return 1; }
rc=0; verify_script_sha256 "$SCRIPT" || rc=$?
[[ "$rc" -eq 2 ]]
unset -f curl
echo "PASS: verify_script_sha256 (match / mismatch / unavailable)"

# 10. build_xray_config_json with Xray-native Hysteria2 (plain, Salamander obfs, Brutal caps, 443 TCP+UDP coexistence)
hy2_plain="${NW_TMP_DIR}/cfg_hy2_plain.json"
build_xray_config_json \
    "$hy2_plain" "none" "UseIPv4" "443" "11111111-1111-1111-1111-111111111111" \
    "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
    "UseIPv4" "true" "wpriv" "172.16.0.2/32" "" \
    "wpub" "162.159.192.1:2408" "[1,2,3]" "ForceIPv4" "1" \
    "true" "443" "MyHy2Pass123" "" "0" "0" "/usr/local/etc/xray/certs/fullchain.pem" "/usr/local/etc/xray/certs/privkey.pem"

hy2_full="${NW_TMP_DIR}/cfg_hy2_full.json"
build_xray_config_json \
    "$hy2_full" "none" "UseIPv4" "443" "11111111-1111-1111-1111-111111111111" \
    "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
    "UseIPv4" "false" "" "" "" \
    "" "" "[0,0,0]" "ForceIPv4" "2" \
    "true" "8443" "MyHy2Pass123" "MyObfsSecret" "200" "500" "/usr/local/etc/xray/certs/fullchain.pem" "/usr/local/etc/xray/certs/privkey.pem"

python3 - "$hy2_plain" "$hy2_full" <<'PYHY2'
import sys, json

plain = json.load(open(sys.argv[1]))
assert len(plain["inbounds"]) == 2
assert plain["inbounds"][0]["tag"] == "vless-reality-in"
assert plain["inbounds"][0]["port"] == 443
hy = plain["inbounds"][1]
assert hy["tag"] == "hysteria2-in"
assert hy["port"] == 443
assert hy["protocol"] == "hysteria"
assert hy["settings"]["version"] == 2
assert hy["settings"]["users"][0]["auth"] == "MyHy2Pass123"
ss = hy["streamSettings"]
assert ss["network"] == "hysteria"
assert ss["security"] == "tls"
assert ss["tlsSettings"]["alpn"] == ["h3"]
assert ss["tlsSettings"]["certificates"][0]["certificateFile"] == "/usr/local/etc/xray/certs/fullchain.pem"
assert ss["hysteriaSettings"]["version"] == 2
assert ss["hysteriaSettings"]["auth"] == "MyHy2Pass123"
assert "finalmask" not in ss

full = json.load(open(sys.argv[2]))
hy2 = full["inbounds"][1]
assert hy2["port"] == 8443
fm = hy2["streamSettings"]["finalmask"]
assert fm["udp"][0]["type"] == "salamander"
assert fm["udp"][0]["settings"]["password"] == "MyObfsSecret"
assert fm["quicParams"]["congestion"] == "brutal"
assert fm["quicParams"]["brutalUp"] == "200 mbps"
assert fm["quicParams"]["brutalDown"] == "500 mbps"
PYHY2
echo "PASS: build_xray_config_json (Hysteria2 plain + Salamander + Brutal + 443 TCP/UDP coexistence)"

# 11. render_client_configs with Hysteria2 enabled (strict skip-cert-verify: false, ports, obfs, URI)
state_set "hy2_enabled" "true"
state_set "hy2_port" "443"
state_set "hy2_sni" "us1-dir.example.com"
state_set "hy2_pass" "Hy2Pass@Test"
state_set "hy2_obfs_pass" "ObfsKey99"
state_set "hy2_up_mbps" "200"
state_set "hy2_down_mbps" "500"
state_set "hy2_hop_range" "20000-50000"

get_installed_xray_ver() { echo "26.7.28"; }
out_hy2=$(render_client_configs "443" "uuid-123" "www.popsci.com" "www.popsci.com:443" "pub-xyz" "abcdef12" "us1-dir.example.com" "us1-rly.example.com" "Test Hy2" "false" "false")
echo "$out_hy2" | grep -q 'type: hysteria2'
echo "$out_hy2" | grep -q 'server: us1-dir.example.com'
echo "$out_hy2" | grep -q 'ports: 20000-50000'
echo "$out_hy2" | grep -q 'hop-interval: 30'
echo "$out_hy2" | grep -q 'obfs: salamander'
echo "$out_hy2" | grep -q 'obfs-password: ObfsKey99'
echo "$out_hy2" | grep -q 'up: "200 Mbps"'
echo "$out_hy2" | grep -q 'down: "500 Mbps"'
echo "$out_hy2" | grep -q 'skip-cert-verify: false'
echo "$out_hy2" | grep -q 'hysteria2://Hy2Pass%40Test@us1-dir.example.com:443/?sni=us1-dir.example.com&mport=20000-50000&obfs=salamander&obfs-password=ObfsKey99#'
! echo "$out_hy2" | grep -q 'insecure=1'
echo "PASS: render_client_configs (Hysteria2 Mihomo YAML + hysteria2:// URI + strict TLS)"

# 12. ensure_udp_buffer_floor respects existing tcpfit tuning (>= 8MB) and writes floor when < 8MB
SYSCTL_UDP_CONF="${NW_TMP_DIR}/50-test-udp.conf"
sysctl() {
    if [[ "${1:-}" == "-n" ]]; then
        echo "16777216"
    fi
    return 0
}
ensure_udp_buffer_floor "silent"
[[ ! -f "$SYSCTL_UDP_CONF" ]] || { echo "FAIL: should not overwrite >= 8MB tcpfit buffer"; exit 1; }

sysctl() {
    if [[ "${1:-}" == "-n" ]]; then
        echo "212992"
    fi
    return 0
}
ensure_udp_buffer_floor "silent"
[[ -f "$SYSCTL_UDP_CONF" ]]
grep -q 'net.core.rmem_max = 8388608' "$SYSCTL_UDP_CONF"
grep -q 'net.core.wmem_max = 8388608' "$SYSCTL_UDP_CONF"
unset -f sysctl
echo "PASS: ensure_udp_buffer_floor (tcpfit-safe skip >= 8MB & floor write < 8MB)"

# 13. domain_matches_san_list exact & RFC 6125 single-label wildcard matching
domain_matches_san_list "us1-cdn.example.com" "us1-dir.example.com, us1-cdn.example.com"
domain_matches_san_list "US1-CDN.EXAMPLE.COM" "*.example.com"
! domain_matches_san_list "a.b.example.com" "*.example.com"
! domain_matches_san_list "example.com" "*.example.com"
! domain_matches_san_list "us1-cdn.example.com" "us1-dir.example.com"
echo "PASS: domain_matches_san_list (exact, wildcard, case-insensitive, strict single-label)"

# 14. build_xray_config_json triple-protocol coexistence (VLESS-Reality 443/tcp + Hysteria2 443/udp + VLESS-XHTTP 8443/tcp CDN & Reality)
xhttp_cdn="${NW_TMP_DIR}/cfg_xhttp_cdn.json"
build_xray_config_json \
    "$xhttp_cdn" "none" "UseIPv4" "443" "11111111-1111-1111-1111-111111111111" \
    "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
    "UseIPv4" "true" "wpriv" "172.16.0.2/32" "" \
    "wpub" "162.159.192.1:2408" "[1,2,3]" "ForceIPv4" "1" \
    "true" "443" "MyHy2Pass123" "" "0" "0" "/usr/local/etc/xray/certs/fullchain.pem" "/usr/local/etc/xray/certs/privkey.pem" \
    "true" "cdn" "8443" "us1-cdn.example.com" "/secretpath99"

xhttp_rel="${NW_TMP_DIR}/cfg_xhttp_reality.json"
build_xray_config_json \
    "$xhttp_rel" "none" "UseIPv4" "443" "11111111-1111-1111-1111-111111111111" \
    "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
    "UseIPv4" "false" "" "" "" \
    "" "" "[0,0,0]" "ForceIPv4" "2" \
    "false" "443" "" "" "0" "0" "/usr/local/etc/xray/certs/fullchain.pem" "/usr/local/etc/xray/certs/privkey.pem" \
    "true" "reality" "2053" "" "relpath01"

xhttp_conflict="${NW_TMP_DIR}/cfg_xhttp_conflict.json"
build_xray_config_json \
    "$xhttp_conflict" "none" "UseIPv4" "443" "11111111-1111-1111-1111-111111111111" \
    "www.popsci.com:443" "www.popsci.com" "privkey" "0123456789abcdef" \
    "UseIPv4" "false" "" "" "" \
    "" "" "[0,0,0]" "ForceIPv4" "2" \
    "false" "443" "" "" "0" "0" "/usr/local/etc/xray/certs/fullchain.pem" "/usr/local/etc/xray/certs/privkey.pem" \
    "true" "cdn" "443" "us1-cdn.example.com" "/conflict"

python3 - "$xhttp_cdn" "$xhttp_rel" "$xhttp_conflict" <<'PYXHTTP'
import sys, json

cdn = json.load(open(sys.argv[1]))
assert [i["tag"] for i in cdn["inbounds"]] == ["vless-reality-in", "hysteria2-in", "vless-xhttp-in"]
xh = cdn["inbounds"][2]
assert xh["port"] == 8443
assert xh["protocol"] == "vless"
assert "flow" not in xh["settings"]["clients"][0]
ss = xh["streamSettings"]
assert ss["network"] == "xhttp"
assert ss["security"] == "tls"
assert ss["tlsSettings"]["alpn"] == ["h2", "http/1.1"]
assert ss["tlsSettings"]["certificates"][0]["certificateFile"] == "/usr/local/etc/xray/certs/fullchain.pem"
assert ss["xhttpSettings"] == {"path": "/secretpath99", "mode": "auto", "host": "us1-cdn.example.com"}

rel = json.load(open(sys.argv[2]))
assert [i["tag"] for i in rel["inbounds"]] == ["vless-reality-in", "vless-xhttp-in"]
xr = rel["inbounds"][1]
assert xr["port"] == 2053
ssr = xr["streamSettings"]
assert ssr["network"] == "xhttp"
assert ssr["security"] == "reality"
assert ssr["realitySettings"]["shortIds"] == ["0123456789abcdef"]
assert ssr["xhttpSettings"] == {"path": "/relpath01", "mode": "auto"}

conf = json.load(open(sys.argv[3]))
assert [i["tag"] for i in conf["inbounds"]] == ["vless-reality-in"], "Conflicting TCP port should skip vless-xhttp-in"
PYXHTTP
echo "PASS: build_xray_config_json (triple-protocol coexistence + XHTTP CDN/Reality + port conflict guard)"

# 15. render_client_configs with VLESS-XHTTP (CDN & Reality)
state_set "xhttp_enabled" "true"
state_set "xhttp_mode" "cdn"
state_set "xhttp_port" "8443"
state_set "xhttp_host" "us1-cdn.example.com"
state_set "xhttp_path" "/cdnpath123"

get_installed_xray_ver() { echo "26.7.28"; }
out_xh_cdn=$(render_client_configs "443" "uuid-123" "www.popsci.com" "www.popsci.com:443" "pub-xyz" "abcdef12" "us1-dir.example.com" "us1-rly.example.com" "Test XHTTP CDN" "false" "false")
echo "$out_xh_cdn" | grep -q '\[XHTTP-CDN\]'
echo "$out_xh_cdn" | grep -q 'network: xhttp'
echo "$out_xh_cdn" | grep -q 'server: us1-cdn.example.com'
echo "$out_xh_cdn" | grep -q 'port: 8443'
echo "$out_xh_cdn" | grep -q 'path: "/cdnpath123"'
echo "$out_xh_cdn" | grep -q 'host: "us1-cdn.example.com"'
echo "$out_xh_cdn" | grep -q 'mode: packet-up'
echo "$out_xh_cdn" | grep -q 'skip-cert-verify: false'
echo "$out_xh_cdn" | grep -q 'vless://uuid-123@us1-cdn.example.com:8443?encryption=none&security=tls&sni=us1-cdn.example.com&fp=chrome&alpn=h2%2Chttp%2F1.1&type=xhttp&host=us1-cdn.example.com&path=%2Fcdnpath123&mode=packet-up#'

state_set "xhttp_mode" "reality"
state_set "xhttp_port" "2053"
out_xh_rel=$(render_client_configs "443" "uuid-123" "www.popsci.com" "www.popsci.com:443" "pub-xyz" "abcdef12" "us1-dir.example.com" "us1-rly.example.com" "Test XHTTP Reality" "false" "false")
echo "$out_xh_rel" | grep -q '\[XHTTP-Reality\]'
echo "$out_xh_rel" | grep -q 'port: 2053'
echo "$out_xh_rel" | grep -q 'mode: stream-one'
echo "$out_xh_rel" | grep -q 'vless://uuid-123@us1-dir.example.com:2053?encryption=none&security=reality&sni=www.popsci.com&fp=chrome&pbk=pub-xyz&sid=abcdef12&type=xhttp&path=%2Fcdnpath123&mode=stream-one#'
echo "PASS: render_client_configs (VLESS-XHTTP CDN & Reality Mihomo YAML + vless:// URI)"

# 16. is_valid_acme_email & ensure_acme_valid_account_email auto-repair for invalid VPS hostnames
is_valid_acme_email "admin@us1-dir.example.com"
! is_valid_acme_email "admin@ubuntu-vps"
! is_valid_acme_email "admin@nodewizard.local"
! is_valid_acme_email "admin@localhost"
! is_valid_acme_email ""

ACME_ACCOUNT_CONF="${NW_TMP_DIR}/acme_account.conf"
cat <<'EOF' > "$ACME_ACCOUNT_CONF"
LOG_FILE="/root/.acme.sh/acme.sh.log"
ACCOUNT_EMAIL='admin@racknerd-vps'
EOF
state_set "acme_email" ""
ensure_acme_valid_account_email "*.myreal.org"
grep -q "^ACCOUNT_EMAIL='admin@myreal.org'$" "$ACME_ACCOUNT_CONF"
grep -q '^LOG_FILE=' "$ACME_ACCOUNT_CONF"
[[ "$(stat -c '%a' "$ACME_ACCOUNT_CONF")" == "600" ]]
echo "PASS: is_valid_acme_email & ensure_acme_valid_account_email (auto-repairs invalid hostname email)"

# 17. probe_xhttp_cdn_endpoint classification (400 CF/direct, 302 Zero Trust Access, 302 redirect, 526, 403, 404, timeout)
curl() {
    printf 'HTTP/2 400 \r\ncf-ray: 8abc123-LAX\r\naccess-control-allow-origin: *\r\n\r\n'
}
out_p400_cf=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret")
echo "$out_p400_cf" | grep -q "HTTP 400"
echo "$out_p400_cf" | grep -q "已过 Cloudflare CDN"

curl() {
    printf 'HTTP/2 400 \r\naccess-control-allow-origin: *\r\n\r\n'
}
out_p400_dir=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "secret/")
echo "$out_p400_dir" | grep -q "https://us1-cdn.example.com:8443/secret/"
echo "$out_p400_dir" | grep -q "灰云直连"

curl() {
    printf 'HTTP/2 302 \r\nlocation: https://myteam.cloudflareaccess.com/cdn-cgi/access/login/us1-cdn.example.com\r\ncf-ray: 8abc124-LAX\r\n\r\n'
}
rc=0; out_p302_zt=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret") || rc=$?
[[ "$rc" -ne 0 ]]
echo "$out_p302_zt" | grep -q "Cloudflare Zero Trust Access"
echo "$out_p302_zt" | grep -q "Bypass"

curl() {
    printf 'HTTP/2 301 \r\nlocation: https://us1-cdn.example.com/secret/\r\n\r\n'
}
rc=0; out_p301=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret") || rc=$?
[[ "$rc" -ne 0 ]]
echo "$out_p301" | grep -q "重定向"

curl() {
    printf 'HTTP/2 526 \r\ncf-ray: 8abc125-LAX\r\n\r\n'
}
rc=0; out_p526=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret") || rc=$?
[[ "$rc" -ne 0 ]]
echo "$out_p526" | grep -q "Cloudflare 526"

curl() {
    printf 'HTTP/2 403 \r\ncf-mitigated: challenge\r\n\r\n'
}
rc=0; out_p403=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret") || rc=$?
[[ "$rc" -ne 0 ]]
echo "$out_p403" | grep -q "HTTP 403"

curl() { return 28; }
rc=0; out_ptmo=$(probe_xhttp_cdn_endpoint "us1-cdn.example.com" "8443" "/secret") || rc=$?
[[ "$rc" -ne 0 ]]
echo "$out_ptmo" | grep -q "探测超时"
unset -f curl
echo "PASS: probe_xhttp_cdn_endpoint (400 CF/direct, 302 Zero Trust Access, 301 redirect, 526, 403, timeout)"

echo "ALL NODEWIZARD TESTS PASSED!"
