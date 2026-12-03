# ── 2. 动态地理探测与 Reality 伪装源站健康探测 ────────────────────────────────
extract_json_str() {
    local json="$1"
    local key="$2"
    if command -v jq >/dev/null 2>&1; then
        echo "$json" | jq -r ".${key} // empty" 2>/dev/null
    else
        echo "$json" | grep -oE "\"${key}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -n1 | sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*"([^"]*)"$/\1/'
    fi
}

detect_node_geo() {
    if ! command -v curl >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq >/dev/null 2>&1 || true
        apt-get install -y -qq curl ca-certificates >/dev/null 2>&1 || true
    fi

    local ip_candidate="" ep
    SERVER_IP="127.0.0.1"
    for ep in "https://api.ipify.org" "https://ifconfig.me/ip" "https://icanhazip.com"; do
        ip_candidate=$(curl -fsSL4 --max-time 4 "$ep" 2>/dev/null | tr -d '[:space:]' || echo "")
        if is_valid_ipv4 "$ip_candidate"; then
            SERVER_IP="$ip_candidate"
            break
        fi
    done

    # 检测是否有全局物理公网 IPv6 (严格过滤 wg*/tun*/tap*/warp*/docker* 等虚拟隧道网卡，防误判 WARP 地址)
    NODE_IPV6=$(ip -6 -o addr show scope global 2>/dev/null | awk '$2 !~ /^(wg|tun|tap|warp|docker|veth|br-)/ {print $4}' | awk -F'/' 'NR==1{print $1}')

    local geo_ok=false
    if [[ "$SERVER_IP" != "127.0.0.1" ]]; then
        local geo_https
        geo_https=$(curl -fsSL4 --max-time 4 "https://ipwho.is/${SERVER_IP}" 2>/dev/null || echo "")
        if [[ -n "$geo_https" ]] && echo "$geo_https" | grep -q '"success":true'; then
            NODE_CC=$(extract_json_str "$geo_https" "country_code" | tr '[:lower:]' '[:upper:]')
            NODE_COUNTRY=$(extract_json_str "$geo_https" "country")
            NODE_CITY=$(extract_json_str "$geo_https" "city")
            if command -v jq >/dev/null 2>&1; then
                NODE_ISP=$(echo "$geo_https" | jq -r '.connection.isp // .connection.org // "Cloud Provider"' 2>/dev/null)
            else
                NODE_ISP=$(extract_json_str "$geo_https" "isp")
            fi
            [[ -n "$NODE_CC" ]] && geo_ok=true
        fi

        if [[ "$geo_ok" == "false" ]]; then
            local geo_json status
            geo_json=$(curl -fsSL4 --max-time 4 "http://ip-api.com/json/${SERVER_IP}?fields=status,country,countryCode,city,isp,query" 2>/dev/null || echo "{}")
            status=$(extract_json_str "$geo_json" "status")
            if [[ "$status" == "success" ]]; then
                NODE_CC=$(extract_json_str "$geo_json" "countryCode" | tr '[:lower:]' '[:upper:]')
                NODE_COUNTRY=$(extract_json_str "$geo_json" "country")
                NODE_CITY=$(extract_json_str "$geo_json" "city")
                NODE_ISP=$(extract_json_str "$geo_json" "isp")
                geo_ok=true
            fi
        fi
    fi

    if [[ "$geo_ok" == "false" ]]; then
        NODE_CC="US"
        NODE_COUNTRY="United States"
        NODE_CITY="Los Angeles"
        NODE_ISP="Cloud Provider"
    fi
    NODE_CITY="${NODE_CITY:-Unknown}"
    NODE_ISP="${NODE_ISP:-Cloud Provider}"

    case "$NODE_CC" in
        US) NODE_FLAG="🇺🇸" ;;
        JP) NODE_FLAG="🇯🇵" ;;
        HK) NODE_FLAG="🇭🇰" ;;
        SG) NODE_FLAG="🇸🇬" ;;
        TW) NODE_FLAG="🇹🇼" ;;
        KR) NODE_FLAG="🇰🇷" ;;
        GB|UK) NODE_FLAG="🇬🇧" ;;
        DE) NODE_FLAG="🇩🇪" ;;
        FR) NODE_FLAG="🇫🇷" ;;
        CA) NODE_FLAG="🇨🇦" ;;
        AU) NODE_FLAG="🇦🇺" ;;
        NL) NODE_FLAG="🇳🇱" ;;
        *)  NODE_FLAG="🌐" ;;
    esac
}

probe_reality_target() {
    local target="$1"
    local host="${target%%:*}"
    local port="${target##*:}"
    [[ "$port" == "$host" || -z "$port" ]] && port="443"

    local tls_out="" tls_ok=false alpn_h2=false rtt_ms="N/A"
    if command -v openssl >/dev/null 2>&1; then
        tls_out=$(timeout 5 openssl s_client -connect "${host}:${port}" -servername "$host" -tls1_3 -alpn h2 </dev/null 2>/dev/null || true)
        if echo "$tls_out" | grep -qE 'TLSv1\.3|Protocol[[:space:]]*:[[:space:]]*TLSv1\.3'; then
            tls_ok=true
        fi
        if echo "$tls_out" | grep -qE 'ALPN protocol:[[:space:]]*h2'; then
            alpn_h2=true
        fi
    fi

    if command -v curl >/dev/null 2>&1; then
        local t_conn
        t_conn=$(curl -s4I --max-time 4 -o /dev/null -w '%{time_connect}' "https://${host}:${port}" 2>/dev/null || echo "")
        if [[ "$t_conn" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
            rtt_ms=$(awk -v t="$t_conn" 'BEGIN { printf "%.1f ms", t * 1000 }')
        fi
    fi

    if [[ "$tls_ok" == "true" ]]; then
        local h2_badge="${GREEN}h2 ✅${NC}"
        [[ "$alpn_h2" == "false" ]] && h2_badge="${YELLOW}未协商 h2 ⚠️${NC}"
        msg_ok "伪装源站体检通过: ${BOLD}${host}:${port}${NC} [TLS 1.3 ✅ | ALPN: ${h2_badge} | TCP 建连 RTT: ${CYAN}${rtt_ms}${NC}]"
        return 0
    else
        msg_warn "伪装源站体检异常: ${BOLD}${host}:${port}${NC} 未能完成 TLS 1.3 握手 (RTT: ${rtt_ms})，Reality 可能握手失败！"
        return 1
    fi
}
