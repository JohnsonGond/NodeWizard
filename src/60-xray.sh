# ── 5. IPv6 治理、Reality 源站选择、WARP 连通性优选与纯 jq Xray 配置构建 ────────
manage_ipv6_menu() {
    while true; do
        print_banner
        echo -e "${BOLD}${CYAN}🌐【IPv6 双栈网络治理与出站策略管理】${NC}\n"

        local sys_dis
        sys_dis=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo "0")
        local xray_v6_strat="原生直连"
        if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
            local v6_tag
            v6_tag=$(jq -r '.routing.rules[] | select((.ip // []) | index("::/0")) | .outboundTag' /usr/local/etc/xray/config.json 2>/dev/null | head -n1 || echo "")
            if [[ "$v6_tag" == "block" ]]; then
                xray_v6_strat="出站阻断 (Block ::/0)"
            elif [[ "$v6_tag" == "warp" ]]; then
                xray_v6_strat="WARP IPv6 兜底"
            fi
        fi

        echo -e "当前系统运行状态:"
        if [[ "$sys_dis" == "1" ]]; then
            echo -e "  * 系统内核状态: ${BOLD}${RED}已全局彻底禁用 (disable_ipv6=1，绝无泄漏)${NC}"
        else
            echo -e "  * 系统内核状态: ${BOLD}${GREEN}正常启用 (内核协议栈活跃)${NC}"
        fi
        echo -e "  * 节点原生 IPv6: ${BOLD}${MAGENTA}${NODE_IPV6:-无原生公网 IPv6}${NC}"
        echo -e "  * Xray 代理策略: ${BOLD}${CYAN}${xray_v6_strat}${NC}\n"

        echo -e "请选择针对此节点的 IPv6 治理模式："
        echo -e "  ${BOLD}[1]${NC} ${RED}🛡️ 系统内核级彻底禁用 IPv6 (最彻底方案，100% 杜绝任何 IPv6 泄露)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${GREEN}🧱 代理层出站阻断 (Block ::/0 + DoH UseIPv4，保留 VPS 入站)${NC}"
        echo -e "  ${BOLD}[3]${NC} ${CYAN}☁️ IPv6 转 Cloudflare WARP 兜底 (隐藏原生 IPv6，展示 Cloudflare IPv6)${NC}"
        echo -e "  ${BOLD}[4]${NC} ${YELLOW}🔄 恢复正常/原生双栈直连 (一键解除内核与代理阻断，恢复正常出站)${NC}"
        echo -e "  ${BOLD}[0]${NC} 返回上级主菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-4]: " v6_choice

        case "$v6_choice" in
            1)
                msg_info "正在系统内核层面彻底禁用 IPv6 协议栈..."
                apply_kernel_ipv6_state "disable"
                IPV6_STRATEGY="1"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    setup_xray_and_warp "silent"
                fi
                detect_node_geo
                msg_ok "系统内核级 IPv6 协议栈已彻底关闭！测试网站绝无泄露可能。"
                sleep 2
                ;;
            2)
                msg_info "正在恢复内核 IPv6 栈并配置 Xray 代理层出站阻断..."
                apply_kernel_ipv6_state "enable"
                IPV6_STRATEGY="2"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    setup_xray_and_warp "silent"
                fi
                msg_ok "代理层 IPv6 出站阻断策略配置生效！"
                sleep 2
                ;;
            3)
                msg_info "正在恢复内核 IPv6 栈并配置 Xray 代理层 WARP 兜底..."
                apply_kernel_ipv6_state "enable"
                IPV6_STRATEGY="3"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    setup_xray_and_warp "silent"
                fi
                msg_ok "IPv6 走 WARP 出站策略配置生效！"
                sleep 2
                ;;
            4)
                msg_info "正在恢复原生 IPv6 双栈直连状态..."
                apply_kernel_ipv6_state "enable"
                IPV6_STRATEGY="4"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    setup_xray_and_warp "silent"
                fi
                msg_ok "已全面恢复正常双栈连接！原生 IPv6 出入站已全面解锁。"
                sleep 2
                ;;
            0)
                break
                ;;
            *)
                msg_warn "输入无效，请重新选择。"
                sleep 1
                ;;
        esac
    done
}

configure_ipv6_policy() {
    msg_step "【Step 5/7】IPv6 双栈网络治理与防泄露策略配置"

    IPV6_STRATEGY="1"

    if [[ -n "$NODE_IPV6" ]]; then
        echo -e "${BOLD}${CYAN}[INFO] 检测到当前实例具备公网 IPv6 双栈能力 (IPv6: ${NODE_IPV6})${NC}"
        echo -e "为防止测试网站或 WebRTC 探测直接暴露 VPS 原生 IPv6 地址，请选择治理方案："
        echo -e "  ${BOLD}[1]${NC} ${RED}🛡️ 系统内核级彻底禁用 IPv6 (最彻底方案，100% 杜绝任何 IPv6 泄露，最推荐)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${GREEN}🧱 代理层出站阻断 (Block ::/0 + DoH UseIPv4，保留 VPS 入站)${NC}"
        echo -e "  ${BOLD}[3]${NC} ${CYAN}☁️ IPv6 转 Cloudflare WARP 兜底 (隐藏原生 IPv6，展示 Cloudflare IPv6)${NC}"
        echo -e "  ${BOLD}[4]${NC} ${YELLOW}🔄 保持双栈原生直连 (不限制 IPv6)${NC}"
        echo ""
        read -rp "请选择 IPv6 出站策略 [1-4] (默认 1): " input_v6_strat
        IPV6_STRATEGY=${input_v6_strat:-1}

        case "$IPV6_STRATEGY" in
            1)
                msg_info "正在系统内核层面彻底禁用 IPv6 协议栈 (disable_ipv6=1)..."
                apply_kernel_ipv6_state "disable"
                msg_ok "系统内核级已彻底禁用 IPv6 协议栈！任何测试站绝无探测到 IPv6 的可能。"
                ;;
            2)
                apply_kernel_ipv6_state "enable"
                msg_ok "选定策略: 【代理层拦截 IPv6 出站】(DNS 锁死 UseIPv4 + Block ::/0)"
                ;;
            3)
                apply_kernel_ipv6_state "enable"
                msg_ok "选定策略: 【IPv6 走 WARP 兜底出站】(对外展示 Cloudflare IPv6)"
                ;;
            *)
                IPV6_STRATEGY="4"
                apply_kernel_ipv6_state "enable"
                msg_ok "选定策略: 【保持双栈原生直连】"
                ;;
        esac
    else
        msg_ok "当前机器为纯 IPv4 实例，自动启用【纯净 IPv4 闭环】保障。"
    fi
}

select_reality_target() {
    msg_step "【Step 6/7】自适应 Reality 伪装源站配置"

    local default_target="www.popsci.com:443"
    if [[ "$NODE_CC" == "JP" ]]; then
        default_target="www.yahoo.co.jp:443"
    fi

    if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        local curr_t
        curr_t=$(jq -r '.inbounds[0].streamSettings.realitySettings.target // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        [[ -n "$curr_t" ]] && default_target="$curr_t"
    fi

    while true; do
        echo -e "依据节点位置 (${NODE_FLAG} ${NODE_COUNTRY})，为您智能优选候选源站 (原生支持 HTTP/2 与 TLS 1.3):"
        if [[ "$NODE_CC" == "JP" ]]; then
            echo -e "  [1] ${BOLD}${GREEN}www.yahoo.co.jp:443${NC}      (🇯🇵 日本本地超高权重门户，延迟极低，首选推荐)"
            echo -e "  [2] www.popsci.com:443       (Fastly 顶级源站，信誉极高)"
            echo -e "  [3] addons.mozilla.org:443   (Mozilla 官方顶级站)"
            echo -e "  [4] download.docker.com:443  (Docker 官方源站)"
        else
            echo -e "  [1] ${BOLD}${GREEN}www.popsci.com:443${NC}       (Fastly 原生顶级无 CDN 源站，信誉极高，首选推荐)"
            echo -e "  [2] addons.mozilla.org:443   (Mozilla 官方顶级站)"
            echo -e "  [3] download.docker.com:443  (Docker 官方源站)"
            echo -e "  [4] images.unsplash.com:443  (Unsplash 高吞吐静态图床)"
        fi
        echo -e "  [0] 手动输入自定义伪装源站"
        echo ""
        read -rp "请选择伪装源站 [0-4] (直接回车默认 [1] ${default_target}): " target_choice
        target_choice=${target_choice:-1}

        if [[ "$NODE_CC" == "JP" ]]; then
            case "$target_choice" in
                1) REALITY_TARGET="$default_target" ;;
                2) REALITY_TARGET="www.popsci.com:443" ;;
                3) REALITY_TARGET="addons.mozilla.org:443" ;;
                4) REALITY_TARGET="download.docker.com:443" ;;
                0)
                    read -rp "请输入自定义伪装源站 (域名:443): " custom_target
                    REALITY_TARGET="${custom_target:-$default_target}"
                    ;;
                *) REALITY_TARGET="$default_target" ;;
            esac
        else
            case "$target_choice" in
                1) REALITY_TARGET="$default_target" ;;
                2) REALITY_TARGET="addons.mozilla.org:443" ;;
                3) REALITY_TARGET="download.docker.com:443" ;;
                4) REALITY_TARGET="images.unsplash.com:443" ;;
                0)
                    read -rp "请输入自定义伪装源站 (域名:443): " custom_target
                    REALITY_TARGET="${custom_target:-$default_target}"
                    ;;
                *) REALITY_TARGET="$default_target" ;;
            esac
        fi

        REALITY_TARGET=$(printf '%s' "$REALITY_TARGET" | tr -d '[:space:]')
        if [[ "$REALITY_TARGET" != *:* ]]; then
            REALITY_TARGET="${REALITY_TARGET}:443"
        fi
        REALITY_SNI=$(echo "$REALITY_TARGET" | cut -d':' -f1)

        if ! [[ "$REALITY_SNI" =~ ^[A-Za-z0-9.-]+$ ]]; then
            msg_warn "伪装源站域名 '${REALITY_SNI}' 格式不合法，请重新选择。"
            continue
        fi

        msg_info "正在从本节点实测伪装源站 ${REALITY_TARGET} 的 TLS 1.3 握手与延迟..."
        if probe_reality_target "$REALITY_TARGET"; then
            break
        else
            read -rp "是否重新选择其他伪装源站？[Y/n] (默认 Y): " repick_target
            repick_target=${repick_target:-Y}
            [[ "$repick_target" =~ ^[Yy]$ ]] || break
        fi
    done

    msg_ok "选定 Reality Target: ${BOLD}${GREEN}${REALITY_TARGET}${NC} (SNI: ${REALITY_SNI})"
}

# 实测单个 Cloudflare WARP Endpoint 连通性 (通过临时本地 Xray SOCKS5 探测 cdn-cgi/trace)
# 成功时 stdout 输出真实 WARP 出口 IP 并返回 0，否则返回 1
probe_warp_endpoint() {
    local priv="$1"
    local v4_addr="$2"
    local peer_pub="$3"
    local reserved_json="$4"
    local endpoint="$5"

    command -v xray >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
    init_tmp_dir
    local probe_port probe_cfg pid="" trace_out=""
    probe_port=$(get_random_high_port)
    probe_cfg="${NW_TMP_DIR}/warp_probe_${probe_port}.json"

    jq -n \
        --argjson port "$probe_port" \
        --arg priv "$priv" \
        --arg v4 "$v4_addr" \
        --arg pub "$peer_pub" \
        --arg ep "$endpoint" \
        --argjson res "${reserved_json:-[0,0,0]}" \
        '{
            log: { loglevel: "none" },
            inbounds: [{
                listen: "127.0.0.1",
                port: $port,
                protocol: "socks",
                settings: { udp: false }
            }],
            outbounds: [{
                protocol: "wireguard",
                settings: {
                    secretKey: $priv,
                    address: [$v4],
                    peers: [{ publicKey: $pub, endpoint: $ep }],
                    reserved: $res,
                    mtu: 1280,
                    noKernelTun: true,
                    domainStrategy: "ForceIPv4"
                },
                tag: "warp"
            }]
        }' > "$probe_cfg" 2>/dev/null || return 1
    chmod 600 "$probe_cfg" 2>/dev/null || true

    xray run -c "$probe_cfg" >/dev/null 2>&1 &
    pid=$!
    sleep 0.8

    local ok=1 warp_ip=""
    if kill -0 "$pid" 2>/dev/null; then
        trace_out=$(curl -fsSL --max-time 5 --socks5-hostname "127.0.0.1:${probe_port}" "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || echo "")
        if echo "$trace_out" | grep -qE '^warp=(on|plus)'; then
            warp_ip=$(echo "$trace_out" | awk -F'=' '/^ip=/{print $2; exit}')
            ok=0
        fi
    fi

    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -f "$probe_cfg" 2>/dev/null || true

    if [[ "$ok" -eq 0 ]]; then
        echo "${warp_ip:-unknown}"
        return 0
    fi
    return 1
}

# 自动优选可用的 Cloudflare WARP Endpoint (优先测试已保存/默认端点，失败时自动轮询备选列表)
select_best_warp_endpoint() {
    local priv="$1"
    local v4_addr="$2"
    local peer_pub="$3"
    local reserved_json="$4"
    local preferred="${5:-162.159.192.1:2408}"

    local -a candidates=("$preferred")
    local ep
    for ep in "${WARP_ENDPOINTS[@]}"; do
        [[ "$ep" != "$preferred" ]] && candidates+=("$ep")
    done

    local exit_ip=""
    for ep in "${candidates[@]}"; do
        if exit_ip=$(probe_warp_endpoint "$priv" "$v4_addr" "$peer_pub" "$reserved_json" "$ep"); then
            echo "${ep}|${exit_ip}"
            return 0
        fi
    done
    return 1
}

# 纯 jq 结构化构建 Xray 生产级 config.json (支持 VLESS-Reality 与可选 Xray 原生 Hysteria2 共存)
build_xray_config_json() {
    local out_file="$1"
    local access_log_val="$2"
    local dns_query_strat="$3"
    local xray_port="$4"
    local vless_uuid="$5"
    local reality_target="$6"
    local reality_sni="$7"
    local reality_priv_key="$8"
    local reality_short_id="$9"
    local freedom_dom_strat="${10}"
    local has_warp="${11}"
    local warp_priv="${12}"
    local warp_v4="${13}"
    local warp_v6="${14}"
    local warp_peer_pub="${15}"
    local warp_endpoint="${16}"
    local warp_reserved="${17}"
    local warp_dom_strat="${18}"
    local ipv6_strategy="${19}"
    # 可选 Hysteria2 入站参数 (v2.7.0)
    local hy2_enabled="${20:-false}"
    local hy2_port="${21:-443}"
    local hy2_pass="${22:-}"
    local hy2_obfs_pass="${23:-}"
    local hy2_up_mbps="${24:-0}"
    local hy2_down_mbps="${25:-0}"
    local cert_full="${26:-$CERT_FULLCHAIN}"
    local cert_key="${27:-$CERT_PRIVKEY}"
    # 可选 VLESS-XHTTP 入站参数 (v2.7.5: cdn 小黄云急救模式 / reality 直连模式)
    local xhttp_enabled="${28:-false}"
    local xhttp_mode="${29:-cdn}"
    local xhttp_port="${30:-8443}"
    local xhttp_host="${31:-}"
    local xhttp_path="${32:-/xhttp}"

    local warp_addrs_json
    if [[ "$ipv6_strategy" == "3" && -n "$warp_v6" ]]; then
        warp_addrs_json=$(jq -nc --arg v4 "$warp_v4" --arg v6 "$warp_v6" '[$v4, $v6]')
    else
        warp_addrs_json=$(jq -nc --arg v4 "$warp_v4" '[$v4]')
    fi

    local v6_outbound=""
    case "$ipv6_strategy" in
        1|2) v6_outbound="block" ;;
        3)
            if [[ "$has_warp" == "true" ]]; then
                v6_outbound="warp"
            else
                v6_outbound="block"
            fi
            ;;
        *) v6_outbound="" ;;
    esac

    local warp_or_direct="direct"
    [[ "$has_warp" == "true" ]] && warp_or_direct="warp"

    # 构造可选 Hysteria2 入站 JSON 对象 (严格对齐 Xray-core v26.3.27+ hysteria.go & transport_method.go 规范)
    local hy2_inbound_json="[]"
    if [[ "$hy2_enabled" == "true" && -n "$hy2_pass" ]]; then
        local hy2_finalmask="null"
        local has_obfs="false" has_bw="false"
        [[ -n "$hy2_obfs_pass" ]] && has_obfs="true"
        if [[ "$hy2_up_mbps" =~ ^[0-9]+$ && "$hy2_down_mbps" =~ ^[0-9]+$ ]] && (( hy2_up_mbps > 0 || hy2_down_mbps > 0 )); then
            has_bw="true"
        fi

        if [[ "$has_obfs" == "true" || "$has_bw" == "true" ]]; then
            hy2_finalmask=$(jq -nc \
                --argjson has_obfs "$has_obfs" \
                --arg obfs_pw "$hy2_obfs_pass" \
                --argjson has_bw "$has_bw" \
                --argjson up "${hy2_up_mbps:-0}" \
                --argjson down "${hy2_down_mbps:-0}" \
                '(
                    (if $has_obfs then { udp: [{ type: "salamander", settings: { password: $obfs_pw } }] } else {} end)
                    + (if $has_bw then {
                        quicParams: (
                            { congestion: "brutal" }
                            + (if $up > 0 then { brutalUp: ("\($up) mbps") } else {} end)
                            + (if $down > 0 then { brutalDown: ("\($down) mbps") } else {} end)
                        )
                    } else {} end)
                )')
        fi

        hy2_inbound_json=$(jq -nc \
            --argjson hport "${hy2_port:-443}" \
            --arg hpass "$hy2_pass" \
            --arg cfull "$cert_full" \
            --arg ckey "$cert_key" \
            --argjson fmask "$hy2_finalmask" \
            '[{
                tag: "hysteria2-in",
                port: $hport,
                protocol: "hysteria",
                settings: {
                    version: 2,
                    users: [
                        {
                            auth: $hpass,
                            level: 0,
                            email: "hy2@nodewizard"
                        }
                    ]
                },
                streamSettings: (
                    {
                        network: "hysteria",
                        security: "tls",
                        tlsSettings: {
                            alpn: ["h3"],
                            certificates: [
                                {
                                    certificateFile: $cfull,
                                    keyFile: $ckey
                                }
                            ]
                        },
                        hysteriaSettings: {
                            version: 2,
                            auth: $hpass,
                            udpIdleTimeout: 60
                        }
                    }
                    + (if $fmask != null then { finalmask: $fmask } else {} end)
                ),
                sniffing: {
                    enabled: true,
                    destOverride: ["http", "tls", "quic"]
                }
            }]')
    fi

    # 构造可选 VLESS + XHTTP 入站 JSON 对象 (支持 cdn 真证书 TLS 回源模式 与 reality 直连模式)
    local xhttp_inbound_json="[]"
    if [[ "$xhttp_enabled" == "true" && "$xhttp_port" != "$xray_port" ]]; then
        [[ "$xhttp_path" != /* ]] && xhttp_path="/${xhttp_path}"
        if [[ "$xhttp_mode" == "reality" ]]; then
            xhttp_inbound_json=$(jq -nc \
                --argjson xport "${xhttp_port:-8443}" \
                --arg uuid "$vless_uuid" \
                --arg target "$reality_target" \
                --arg sni "$reality_sni" \
                --arg priv "$reality_priv_key" \
                --arg sid "$reality_short_id" \
                --arg xpath "$xhttp_path" \
                '[{
                    tag: "vless-xhttp-in",
                    port: $xport,
                    protocol: "vless",
                    settings: {
                        clients: [
                            {
                                id: $uuid
                            }
                        ],
                        decryption: "none"
                    },
                    streamSettings: {
                        network: "xhttp",
                        security: "reality",
                        realitySettings: {
                            show: false,
                            target: $target,
                            xver: 0,
                            serverNames: [$sni],
                            privateKey: $priv,
                            shortIds: [$sid],
                            minClientVer: "0.0.0"
                        },
                        xhttpSettings: {
                            path: $xpath,
                            mode: "auto"
                        }
                    },
                    sniffing: {
                        enabled: true,
                        destOverride: ["http", "tls", "quic"]
                    }
                }]')
        else
            xhttp_inbound_json=$(jq -nc \
                --argjson xport "${xhttp_port:-8443}" \
                --arg uuid "$vless_uuid" \
                --arg xhost "$xhttp_host" \
                --arg xpath "$xhttp_path" \
                --arg cfull "$cert_full" \
                --arg ckey "$cert_key" \
                '[{
                    tag: "vless-xhttp-in",
                    port: $xport,
                    protocol: "vless",
                    settings: {
                        clients: [
                            {
                                id: $uuid
                            }
                        ],
                        decryption: "none"
                    },
                    streamSettings: {
                        network: "xhttp",
                        security: "tls",
                        tlsSettings: {
                            alpn: ["h2", "http/1.1"],
                            certificates: [
                                {
                                    certificateFile: $cfull,
                                    keyFile: $ckey
                                }
                            ]
                        },
                        xhttpSettings: (
                            {
                                path: $xpath,
                                mode: "auto"
                            }
                            + (if ($xhost | length) > 0 then { host: $xhost } else {} end)
                        )
                    },
                    sniffing: {
                        enabled: true,
                        destOverride: ["http", "tls", "quic"]
                    }
                }]')
        fi
    fi

    jq -n \
        --arg access_log "$access_log_val" \
        --arg dns_qs "$dns_query_strat" \
        --argjson port "$xray_port" \
        --arg uuid "$vless_uuid" \
        --arg target "$reality_target" \
        --arg sni "$reality_sni" \
        --arg priv "$reality_priv_key" \
        --arg sid "$reality_short_id" \
        --arg freedom_ds "$freedom_dom_strat" \
        --argjson has_warp "$( [[ "$has_warp" == "true" ]] && echo true || echo false )" \
        --arg w_priv "$warp_priv" \
        --argjson w_addrs "$warp_addrs_json" \
        --arg w_peer "$warp_peer_pub" \
        --arg w_ep "${warp_endpoint:-162.159.192.1:2408}" \
        --argjson w_res "${warp_reserved:-[0,0,0]}" \
        --arg w_ds "$warp_dom_strat" \
        --arg v6_out "$v6_outbound" \
        --arg w_or_d "$warp_or_direct" \
        --argjson hy2_in "$hy2_inbound_json" \
        --argjson xhttp_in "$xhttp_inbound_json" \
        '{
            log: {
                access: $access_log,
                error: "/var/log/xray/error.log",
                loglevel: "warning"
            },
            dns: {
                queryStrategy: $dns_qs,
                servers: [
                    "https://1.1.1.1/dns-query",
                    "https://8.8.8.8/dns-query",
                    "1.1.1.1",
                    "8.8.8.8",
                    "localhost"
                ]
            },
            inbounds: (
                [
                    {
                        tag: "vless-reality-in",
                        port: $port,
                        protocol: "vless",
                        settings: {
                            clients: [
                                {
                                    id: $uuid,
                                    flow: "xtls-rprx-vision"
                                }
                            ],
                            decryption: "none"
                        },
                        streamSettings: {
                            network: "tcp",
                            security: "reality",
                            realitySettings: {
                                show: false,
                                target: $target,
                                xver: 0,
                                serverNames: [$sni],
                                privateKey: $priv,
                                shortIds: [$sid],
                                minClientVer: "0.0.0"
                            }
                        },
                        sniffing: {
                            enabled: true,
                            destOverride: ["http", "tls", "quic"]
                        }
                    }
                ]
                + $hy2_in
                + $xhttp_in
            ),
            outbounds: (
                [
                    {
                        protocol: "freedom",
                        streamSettings: {
                            sockopt: {
                                domainStrategy: $freedom_ds
                            }
                        },
                        tag: "direct"
                    },
                    {
                        protocol: "blackhole",
                        tag: "block"
                    }
                ]
                + (if $has_warp then [
                    {
                        protocol: "wireguard",
                        settings: {
                            secretKey: $w_priv,
                            address: $w_addrs,
                            peers: [
                                {
                                    publicKey: $w_peer,
                                    endpoint: $w_ep
                                }
                            ],
                            reserved: $w_res,
                            mtu: 1280,
                            noKernelTun: true,
                            domainStrategy: $w_ds
                        },
                        tag: "warp"
                    }
                ] else [] end)
            ),
            routing: {
                domainStrategy: "IPIfNonMatch",
                rules: (
                    [
                        {
                            type: "field",
                            outboundTag: "block",
                            domain: [
                                "domain:geolocation.googleapis.com",
                                "domain:geocode.googleapis.com",
                                "domain:userlocation.googleapis.com",
                                "domain:userlocations.googleapis.com",
                                "domain:locationhistory-pa.googleapis.com",
                                "domain:locationhistoryaggregates-pa.googleapis.com",
                                "domain:locationhistoryplacedetails-pa.googleapis.com",
                                "domain:semanticlocation-pa.googleapis.com",
                                "domain:gs-loc.apple.com",
                                "domain:gs-loc-cn.apple.com",
                                "domain:maps-api.apple.com",
                                "domain:ls.apple.com",
                                "domain:location.services.mozilla.com",
                                "domain:api.beacondb.net",
                                "domain:location.microsoft.com",
                                "domain:inference.location.live.net",
                                "domain:api.skyhookwireless.com"
                            ]
                        },
                        {
                            type: "field",
                            ip: ["geoip:private"],
                            outboundTag: "block"
                        },
                        {
                            type: "field",
                            protocol: ["bittorrent"],
                            outboundTag: "block"
                        }
                    ]
                    + (if ($v6_out | length) > 0 then [
                        {
                            type: "field",
                            ip: ["::/0"],
                            outboundTag: $v6_out
                        }
                    ] else [] end)
                    + [
                        {
                            type: "field",
                            domain: [
                                "domain:play.google.com",
                                "domain:play-fe.googleapis.com",
                                "domain:play.googleapis.com",
                                "domain:play-lh.googleusercontent.com",
                                "domain:gvt1.com",
                                "domain:gvt2.com",
                                "domain:gvt3.com",
                                "domain:xn--ngstr-lra8j.com",
                                "domain:maven.google.com",
                                "domain:storage-download.googleapis.com",
                                "domain:googleapis.cn",
                                "domain:android.clients.google.com",
                                "domain:dl.google.com",
                                "domain:dl-ssl.google.com"
                            ],
                            outboundTag: $w_or_d
                        },
                        {
                            type: "field",
                            domain: ["geosite:google"],
                            outboundTag: "direct"
                        },
                        {
                            type: "field",
                            ip: ["geoip:cn"],
                            outboundTag: $w_or_d
                        }
                    ]
                )
            }
        }' > "$out_file"
}

setup_xray_and_warp() {
    local run_mode="${1:-interactive}"
    if [[ "$run_mode" == "interactive" ]]; then
        msg_step "【Step 7/7】部署 Xray 原生核心、WARP 兜底与独家深度路由矩阵"
    fi

    # 0. 确保 REALITY_TARGET、REALITY_SNI、XRAY_PORT 与 IPV6_STRATEGY 已定义
    if [[ -z "${REALITY_TARGET:-}" ]]; then
        if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
            REALITY_TARGET=$(jq -r '.inbounds[0].streamSettings.realitySettings.target // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        fi
        if [[ -z "${REALITY_TARGET:-}" ]]; then
            if [[ "${NODE_CC:-US}" == "JP" ]]; then
                REALITY_TARGET="www.yahoo.co.jp:443"
            else
                REALITY_TARGET="www.popsci.com:443"
            fi
        fi
    fi
    if [[ -z "${REALITY_SNI:-}" ]]; then
        REALITY_SNI=$(echo "$REALITY_TARGET" | cut -d':' -f1)
    fi

    local saved_port
    saved_port=$(state_get "xray_port" "443")
    if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        local cfg_port
        cfg_port=$(jq -r '.inbounds[0].port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        [[ "$cfg_port" =~ ^[0-9]+$ ]] && saved_port="$cfg_port"
    fi
    XRAY_PORT="${saved_port:-443}"

    if [[ "$run_mode" == "interactive" ]]; then
        local occ_proc
        occ_proc=$(ss -tlnp 2>/dev/null | grep -E ":${XRAY_PORT}[[:space:]]" | grep -v 'users:(("xray"' | head -n1 || echo "")
        if [[ -n "$occ_proc" ]]; then
            msg_warn "检测到端口 ${XRAY_PORT}/tcp 已被其他进程占用: ${occ_proc}"
            read -rp "请输入新的 Xray 监听端口 [1024-65535，或直接回车强制使用 ${XRAY_PORT}]: " custom_xport
            if [[ -n "$custom_xport" && "$custom_xport" =~ ^[0-9]+$ ]] && (( custom_xport >= 1 && custom_xport <= 65535 )); then
                XRAY_PORT="$custom_xport"
            fi
        fi
    fi

    if [[ -z "${IPV6_STRATEGY:-}" ]]; then
        local cur_sys_v6
        cur_sys_v6=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo "0")
        if [[ -f /etc/sysctl.d/99-disable-ipv6.conf ]] || [[ "$cur_sys_v6" == "1" ]]; then
            IPV6_STRATEGY="1"
        elif [[ -z "${NODE_IPV6:-}" ]]; then
            IPV6_STRATEGY="2"
        elif [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
            local cur_v6_tag
            cur_v6_tag=$(jq -r '.routing.rules[] | select((.ip // []) | index("::/0")) | .outboundTag' /usr/local/etc/xray/config.json 2>/dev/null | head -n1 || echo "")
            if [[ "$cur_v6_tag" == "block" ]]; then
                IPV6_STRATEGY="2"
            elif [[ "$cur_v6_tag" == "warp" ]]; then
                IPV6_STRATEGY="3"
            elif grep -q '"UseIPv4"' /usr/local/etc/xray/config.json 2>/dev/null; then
                IPV6_STRATEGY="2"
            else
                IPV6_STRATEGY="4"
            fi
        else
            IPV6_STRATEGY="1"
        fi
    fi

    # 1. 选择并安装 Xray 核心轨道
    ensure_kernel_mptcp_disabled
    if [[ "$run_mode" == "interactive" ]]; then
        local cur_xv def_track="1"
        cur_xv=$(get_installed_xray_ver)
        echo ""
        echo -e "请选择要部署的 ${BOLD}${CYAN}Xray-core 内核版本轨道${NC} (随时可通过 ${GREEN}nw${NC} -> ${BOLD}[7]${NC} 自由无损切换)："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🛡️ 中转稳连经典版 (${XRAY_CLASSIC_VER}) [强烈推荐搭配中转机 / nftables 转发 / 链式代理]${NC}"
        echo -e "      * 特性: 强制后量子前最后一个官方版本，TLS ClientHello 保持 ~500B 单包发送"
        echo -e "      * 优势: 彻底规避跨境线路因 mlkem768 握手包膨胀(~1.8KB 双分片)引发的并发流控丢包与 connection closed"
        echo -e "      * 说明: 已自动叠加内核层 MPTCP 禁用 (net.mptcp.enabled=0)；如需跟进 Xray 最新代码安全补丁可选 [2]"
        echo -e "  ${BOLD}[2]${NC} ${YELLOW}🚀 最新后量子加密版 (latest) [适合纯直连或无需过跨境四层中转的场景]${NC}"
        echo -e "      * 特性: 跟进官方最新安全修复，强制启用 X25519MLKEM768 后量子混合密钥交换"
        echo -e "      * 预警: 客户端发出的 ClientHello 膨胀至 ~1.8KB (拆分为 2 个 TCP 分片)，经部分跨境中转易触发断流"
        if [[ -n "$cur_xv" ]]; then
            echo -e "  ${CYAN}(当前已安装版本: v${cur_xv})${NC}"
        fi
        echo ""
        read -rp "请选择 Xray 内核轨道 [1-2] (默认 ${def_track}): " track_choice
        track_choice=${track_choice:-$def_track}
        if [[ "$track_choice" == "2" ]]; then
            XRAY_CORE_TRACK="latest"
        else
            XRAY_CORE_TRACK="classic"
        fi
        if ! install_xray_core_by_track "$XRAY_CORE_TRACK"; then
            msg_err "Xray 核心安装失败，已中止后续配置以免破坏现有环境。"
            return 1
        fi
    elif ! command -v xray >/dev/null 2>&1; then
        if ! install_xray_core_by_track "${XRAY_CORE_TRACK:-classic}"; then
            msg_err "Xray 核心安装失败。"
            return 1
        fi
    fi
    [[ "$run_mode" != "silent" ]] && msg_ok "Xray 核心已就绪 (v$(get_installed_xray_ver))"

    # 2. 创建系统级专用服务账户 xray:xray 并配置最小权限 systemd 沙箱
    getent group xray >/dev/null 2>&1 || groupadd -r xray 2>/dev/null || true
    id -u xray >/dev/null 2>&1 || useradd -r -g xray -M -s /usr/sbin/nologin xray 2>/dev/null || true

    mkdir -p /etc/systemd/system/xray.service.d
    cat <<EOF > /etc/systemd/system/xray.service.d/10-permissions.conf
[Service]
User=xray
Group=xray
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=/var/log/xray
Restart=on-failure
RestartSec=5
LimitNPROC=10000
LimitNOFILE=1000000
RuntimeDirectory=xray
RuntimeDirectoryMode=0755
EOF

    # 3. 密钥与凭据处理 (可复跑识别)
    local reuse_creds=false
    if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        local old_uuid old_priv old_short
        old_uuid=$(jq -r '.inbounds[0].settings.clients[0].id // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        old_priv=$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        old_short=$(jq -r '.inbounds[0].streamSettings.realitySettings.shortIds[0] // empty' /usr/local/etc/xray/config.json 2>/dev/null)

        if [[ -n "$old_uuid" && -n "$old_priv" ]]; then
            local keep_resp="Y"
            if [[ "$run_mode" == "interactive" ]]; then
                echo ""
                msg_info "检测到系统已存在 Xray 生产配置 (UUID: ${old_uuid})"
                read -rp "是否保留现有的 UUID 与 Reality 密钥凭据？[Y/n] (默认 Y，免去重新配置客户端): " keep_resp
                keep_resp=${keep_resp:-Y}
            fi
            if [[ "$keep_resp" =~ ^[Yy]$ ]]; then
                reuse_creds=true
                VLESS_UUID="$old_uuid"
                REALITY_PRIV_KEY="$old_priv"
                REALITY_SHORT_ID="${old_short:-$(openssl rand -hex 8)}"
                REALITY_PUB_KEY=$(xray x25519 -i "$REALITY_PRIV_KEY" 2>/dev/null | grep -iE 'Password|Public' | awk '{print $NF}' || echo "")
                if [[ -z "$REALITY_PUB_KEY" ]]; then
                    msg_warn "未能从已有私钥推算公钥，重新生成 Reality 密钥对..."
                    local x25519_regen
                    x25519_regen=$(xray x25519)
                    REALITY_PRIV_KEY=$(echo "$x25519_regen" | grep -i 'Private' | awk '{print $NF}')
                    REALITY_PUB_KEY=$(echo "$x25519_regen" | grep -iE 'Password|Public' | awk '{print $NF}')
                fi
                [[ "$run_mode" != "silent" ]] && msg_ok "已成功复用现有 VLESS UUID 与 Reality 密钥对！"
            fi
        fi
    fi

    if [[ "$reuse_creds" == "false" ]]; then
        msg_info "生成全新 VLESS UUID 与 x25519 Reality 密钥对..."
        VLESS_UUID=$(xray uuid)
        local x25519_output
        x25519_output=$(xray x25519)
        REALITY_PRIV_KEY=$(echo "$x25519_output" | grep -i 'Private' | awk '{print $NF}')
        REALITY_PUB_KEY=$(echo "$x25519_output" | grep -iE 'Password|Public' | awk '{print $NF}')
        REALITY_SHORT_ID=$(openssl rand -hex 8)
    fi

    # 4. 注册/复用 Cloudflare WARP 原生 WireGuard 出站并优选 Endpoint
    local warp_priv="" warp_v4="" warp_v6="" warp_peer_pub="" warp_reserved="[0, 0, 0]"
    local warp_endpoint
    warp_endpoint=$(state_get "warp_endpoint" "162.159.192.1:2408")
    local has_warp=false
    local warp_cache="/usr/local/etc/xray/warp_account.json"

    if [[ -f "$warp_cache" ]]; then
        warp_priv=$(jq -r '.priv_key // empty' "$warp_cache" 2>/dev/null)
        warp_v4=$(jq -r '.v4_addr // empty' "$warp_cache" 2>/dev/null)
        warp_v6=$(jq -r '.v6_addr // empty' "$warp_cache" 2>/dev/null)
        warp_peer_pub=$(jq -r '.peer_pub // empty' "$warp_cache" 2>/dev/null)
        warp_reserved=$(jq -c '.reserved // [0,0,0]' "$warp_cache" 2>/dev/null)
        if [[ -n "$warp_priv" && -n "$warp_v4" ]]; then
            has_warp=true
            [[ "$run_mode" != "silent" ]] && msg_ok "成功复用现有 Cloudflare WARP 出站凭据 (IPv4: ${warp_v4})"
        fi
    fi

    if [[ "$has_warp" == "false" && -f /usr/local/etc/xray/config.json ]] && grep -q '"tag": "warp"' /usr/local/etc/xray/config.json 2>/dev/null; then
        local w_priv w_v4 w_v6 w_peer w_res w_ep
        w_priv=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.secretKey // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        w_v4=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.address[0] // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        w_v6=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.address[1] // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        w_peer=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.peers[0].publicKey // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        w_ep=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.peers[0].endpoint // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        w_res=$(jq -c '.outbounds[] | select(.tag=="warp") | .settings.reserved // empty' /usr/local/etc/xray/config.json 2>/dev/null)
        if [[ -n "$w_priv" && -n "$w_v4" ]]; then
            warp_priv="$w_priv"
            warp_v4="$w_v4"
            warp_v6="$w_v6"
            warp_peer_pub="$w_peer"
            [[ -n "$w_ep" ]] && warp_endpoint="$w_ep"
            warp_reserved="${w_res:-[0, 0, 0]}"
            has_warp=true
            mkdir -p /usr/local/etc/xray
            jq -n \
                --arg priv "$warp_priv" --arg v4 "$warp_v4" --arg v6 "$warp_v6" \
                --arg pub "$warp_peer_pub" --argjson res "$warp_reserved" \
                '{priv_key:$priv, v4_addr:$v4, v6_addr:$v6, peer_pub:$pub, reserved:$res}' > "$warp_cache"
            chown root:xray "$warp_cache" 2>/dev/null || true
            chmod 640 "$warp_cache" 2>/dev/null || true
            [[ "$run_mode" != "silent" ]] && msg_ok "成功复用现有 Cloudflare WARP 出站凭据 (IPv4: ${warp_v4})"
        fi
    fi

    if [[ "${IPV6_STRATEGY:-1}" == "3" && -z "$warp_v6" ]]; then
        has_warp=false
    fi

    if [[ "$has_warp" == "false" ]]; then
        msg_info "向 Cloudflare API 申请原生 WARP WireGuard 出站凭据..."
        init_tmp_dir
        local tmp_warp="${NW_TMP_DIR}/warp_creds.json"
        python3 - "$tmp_warp" <<'PYEOF'
import sys, urllib.request, json, subprocess, datetime, base64

out_path = sys.argv[1]
try:
    out = subprocess.check_output(['xray', 'wg']).decode()
    priv_key = ''
    pub_key = ''
    for raw_line in out.strip().splitlines():
        if ':' not in raw_line:
            continue
        k, v = raw_line.split(':', 1)
        kl = k.strip().lower()
        val = v.strip()
        if 'private' in kl:
            priv_key = val
        elif 'public' in kl or 'password' in kl:
            pub_key = val
    if not priv_key or not pub_key:
        raise RuntimeError(f"Unable to parse xray wg output: {out!r}")

    url = 'https://api.cloudflareclient.com/v0a3371/reg'
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    payload = {
        'key': pub_key,
        'install_id': '',
        'fcm_token': '',
        'tos': now,
        'model': 'PC',
        'serial_number': '',
        'locale': 'en_US'
    }

    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode('utf-8'),
        headers={'User-Agent': 'okhttp/3.12.1', 'Content-Type': 'application/json; charset=UTF-8'},
        method='POST'
    )

    with urllib.request.urlopen(req, timeout=10) as resp:
        res = json.loads(resp.read().decode())
        cfg = res['config']
        cid = cfg.get('client_id', '')
        reserved = list(base64.b64decode(cid)) if cid else [0, 0, 0]
        peer = cfg['peers'][0]
        v4_addr = cfg['interface']['addresses']['v4'] + '/32'
        v6_raw = cfg['interface']['addresses'].get('v6', '')
        v6_addr = (v6_raw + '/128') if v6_raw else ''

        with open(out_path, 'w') as f:
            json.dump({
                'priv_key': priv_key,
                'v4_addr': v4_addr,
                'v6_addr': v6_addr,
                'peer_pub': peer['public_key'],
                'reserved': reserved
            }, f)
except Exception as e:
    with open(out_path, 'w') as f:
        json.dump({'failed': True, 'error': str(e)}, f)
PYEOF
        chmod 600 "$tmp_warp" 2>/dev/null || true
        if [[ -f "$tmp_warp" ]] && ! grep -q '"failed"' "$tmp_warp"; then
            warp_priv=$(jq -r '.priv_key' "$tmp_warp")
            warp_v4=$(jq -r '.v4_addr' "$tmp_warp")
            warp_v6=$(jq -r '.v6_addr // empty' "$tmp_warp")
            warp_peer_pub=$(jq -r '.peer_pub' "$tmp_warp")
            warp_reserved=$(jq -c '.reserved' "$tmp_warp")
            has_warp=true
            mkdir -p /usr/local/etc/xray
            cp -f "$tmp_warp" "$warp_cache" 2>/dev/null || true
            chown root:xray "$warp_cache" 2>/dev/null || true
            chmod 640 "$warp_cache" 2>/dev/null || true
            shred -u "$tmp_warp" 2>/dev/null || rm -f "$tmp_warp"
            msg_ok "Cloudflare WARP 注册就绪 (内网 IPv4: ${warp_v4})"
        else
            local warp_err=""
            [[ -f "$tmp_warp" ]] && warp_err=$(jq -r '.error // empty' "$tmp_warp" 2>/dev/null || echo "")
            msg_warn "Cloudflare WARP 自动注册受阻 (${warp_err:-网络超时})，优雅回退至全 Direct 直连模式。"
            rm -f "$tmp_warp" 2>/dev/null || true
        fi
    fi

    # 实测并优选 WARP Endpoint (防止某些机房 UDP 2408 阻断导致 Play/CN 分流假通)
    if [[ "$has_warp" == "true" && "$run_mode" == "interactive" ]]; then
        msg_info "正在实测 Cloudflare WARP 隧道连通性并优选可用 Endpoint..."
        local warp_probe_res=""
        if warp_probe_res=$(select_best_warp_endpoint "$warp_priv" "$warp_v4" "$warp_peer_pub" "$warp_reserved" "$warp_endpoint"); then
            warp_endpoint="${warp_probe_res%%|*}"
            local warp_exit_ip="${warp_probe_res##*|}"
            state_set "warp_endpoint" "$warp_endpoint"
            msg_ok "WARP 隧道实测连通 ✅ (优选 Endpoint: ${BOLD}${warp_endpoint}${NC} | 真实出口 IP: ${CYAN}${warp_exit_ip}${NC})"
        else
            msg_warn "所有备选 WARP Endpoint 均探测超时 (当前机房可能限制 UDP 出站)，保留默认配置 ${warp_endpoint}；后续可用 nw test 复测。"
        fi
    fi

    # 5. 计算 DNS 与出站 DomainStrategy
    local dns_query_strat="UseIPv4"
    local freedom_dom_strat="UseIPv4"
    local warp_dom_strat="ForceIPv4"
    case "${IPV6_STRATEGY:-1}" in
        1|2)
            dns_query_strat="UseIPv4"
            freedom_dom_strat="UseIPv4"
            warp_dom_strat="ForceIPv4"
            ;;
        3)
            dns_query_strat="UseIP"
            freedom_dom_strat="UseIPv4"
            warp_dom_strat="ForceIP"
            ;;
        *)
            dns_query_strat="UseIP"
            freedom_dom_strat="UseIP"
            warp_dom_strat="ForceIPv4"
            ;;
    esac

    local access_log_mode access_log_val="/var/log/xray/access.log"
    access_log_mode=$(state_get "access_log" "")
    if [[ -z "$access_log_mode" && -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        local cur_acc
        cur_acc=$(jq -r '.log.access // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        [[ "$cur_acc" == "none" ]] && access_log_mode="none"
    fi
    [[ "$access_log_mode" == "none" ]] && access_log_val="none"

    # 6. 纯 jq 结构化生成 config.json 并原子落盘
    [[ "$run_mode" != "silent" ]] && msg_info "通过 jq 结构化生成 Xray 配置文件: /usr/local/etc/xray/config.json (端口: ${XRAY_PORT}/tcp)..."
    mkdir -p /usr/local/etc/xray /var/log/xray /usr/local/share/xray
    chown -R xray:xray /var/log/xray /usr/local/share/xray 2>/dev/null || true
    chmod 750 /var/log/xray 2>/dev/null || true

    if [[ -f /usr/local/etc/xray/config.json ]]; then
        local cfg_bak="/usr/local/etc/xray/config.json.bak_$(date +%Y%m%d%H%M%S)"
        ( umask 027 && cp /usr/local/etc/xray/config.json "$cfg_bak" )
        chown root:xray "$cfg_bak" 2>/dev/null || true
        chmod 640 "$cfg_bak" 2>/dev/null || true
        ls -1t /usr/local/etc/xray/config.json.bak_* 2>/dev/null | tail -n +6 | xargs -r rm -f 2>/dev/null || true
    fi

    # 读取持久化 Hysteria2 入站状态 (仅在开启且有效证书存在时一并写入 config.json)
    local hy2_en hy2_port hy2_pass hy2_obfs hy2_up hy2_down hy2_hop
    hy2_en=$(state_get "hy2_enabled" "false")
    hy2_port=$(state_get "hy2_port" "443")
    hy2_pass=$(state_get "hy2_pass" "")
    hy2_obfs=$(state_get "hy2_obfs_pass" "")
    hy2_up=$(state_get "hy2_up_mbps" "0")
    hy2_down=$(state_get "hy2_down_mbps" "0")
    hy2_hop=$(state_get "hy2_hop_range" "")

    if [[ "$hy2_en" == "true" ]]; then
        if ! has_valid_tls_cert || [[ -z "$hy2_pass" ]]; then
            msg_warn "Hysteria2 处于开启状态但未检测到有效 TLS 证书或密码，本次暂跳过 Hysteria2 入站以免 Xray 启动失败。"
            hy2_en="false"
        else
            ensure_cert_permissions
        fi
    fi

    # 读取持久化 VLESS-XHTTP 入站状态 (支持 cdn 真证书回源 / reality 直连双模式)
    local xhttp_en xhttp_mode xhttp_port xhttp_host xhttp_path
    xhttp_en=$(state_get "xhttp_enabled" "false")
    xhttp_mode=$(state_get "xhttp_mode" "cdn")
    xhttp_port=$(state_get "xhttp_port" "8443")
    xhttp_host=$(state_get "xhttp_host" "")
    xhttp_path=$(state_get "xhttp_path" "/xhttp")

    if [[ "$xhttp_en" == "true" ]]; then
        if [[ "$xhttp_port" == "$XRAY_PORT" ]]; then
            msg_warn "VLESS-XHTTP 端口 (${xhttp_port}/tcp) 与主力 VLESS-Reality 端口冲突，本次暂跳过 XHTTP 入站。"
            xhttp_en="false"
        elif [[ "$xhttp_mode" != "reality" ]]; then
            if ! has_valid_tls_cert || [[ -z "$xhttp_host" ]]; then
                msg_warn "VLESS-XHTTP (CDN 模式) 处于开启状态但未检测到有效 TLS 证书或 CDN 域名，本次暂跳过以免 Xray 启动失败。"
                xhttp_en="false"
            else
                ensure_cert_permissions
            fi
        fi
    fi

    init_tmp_dir
    local tmp_cfg="${NW_TMP_DIR}/xray_config.json"
    if ! build_xray_config_json \
        "$tmp_cfg" "$access_log_val" "$dns_query_strat" "$XRAY_PORT" "$VLESS_UUID" \
        "$REALITY_TARGET" "$REALITY_SNI" "$REALITY_PRIV_KEY" "$REALITY_SHORT_ID" \
        "$freedom_dom_strat" "$has_warp" "$warp_priv" "$warp_v4" "$warp_v6" \
        "$warp_peer_pub" "$warp_endpoint" "$warp_reserved" "$warp_dom_strat" "${IPV6_STRATEGY:-1}" \
        "$hy2_en" "$hy2_port" "$hy2_pass" "$hy2_obfs" "$hy2_up" "$hy2_down" "$CERT_FULLCHAIN" "$CERT_PRIVKEY" \
        "$xhttp_en" "$xhttp_mode" "$xhttp_port" "$xhttp_host" "$xhttp_path" \
        || ! jq empty "$tmp_cfg" >/dev/null 2>&1; then
        msg_err "jq 生成 Xray 配置文件失败！已保留原有生产配置。"
        return 1
    fi

    mv -f "$tmp_cfg" /usr/local/etc/xray/config.json
    chown root:xray /usr/local/etc/xray/config.json 2>/dev/null || chown xray:xray /usr/local/etc/xray/config.json 2>/dev/null || true
    chmod 640 /usr/local/etc/xray/config.json 2>/dev/null || true
    state_set "xray_port" "$XRAY_PORT"

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qw "active"; then
        ufw allow "${XRAY_PORT}/tcp" comment 'Xray Reality Port' >/dev/null 2>&1 || true
        if [[ "$hy2_en" == "true" ]]; then
            ufw allow "${hy2_port}/udp" comment 'Xray Hysteria2 Port' >/dev/null 2>&1 || true
        fi
        if [[ "$xhttp_en" == "true" ]]; then
            ufw allow "${xhttp_port}/tcp" comment 'Xray VLESS-XHTTP Port' >/dev/null 2>&1 || true
        fi
    fi

    if [[ "$hy2_en" == "true" ]]; then
        ensure_udp_buffer_floor "silent"
        if [[ -n "$hy2_hop" ]]; then
            setup_hy2_port_hopping "$hy2_hop" "$hy2_port" "silent" || true
        fi
    fi

    # 7. 配置 Logrotate 轮转规则
    [[ "$run_mode" != "silent" ]] && msg_info "配置 /etc/logrotate.d/xray 日志安全轮转 (每日轮转 / 单文件上限 20MB / 保留 7 份)..."
    cat <<'EOF' > /etc/logrotate.d/xray
/var/log/xray/*.log {
    daily
    rotate 7
    missingok
    notifempty
    compress
    delaycompress
    copytruncate
    maxsize 20M
    su xray xray
    create 0640 xray xray
}
EOF

    # 8. 启动并测试 Xray
    systemctl daemon-reload
    if xray run -test -c /usr/local/etc/xray/config.json >/dev/null 2>&1; then
        chown -R xray:xray /var/log/xray 2>/dev/null || true
        chmod 640 /var/log/xray/*.log 2>/dev/null || true
        systemctl restart xray
        systemctl enable xray >/dev/null 2>&1
        ip link delete wg0 2>/dev/null || true
        if [[ "${IPV6_STRATEGY:-1}" == "1" ]]; then
            apply_kernel_ipv6_state "disable"
        fi
        local listen_summary="${XRAY_PORT}/tcp"
        [[ "$hy2_en" == "true" ]] && listen_summary="${listen_summary} + Hysteria2 ${hy2_port}/udp"
        [[ "$xhttp_en" == "true" ]] && listen_summary="${listen_summary} + XHTTP ${xhttp_port}/tcp"
        [[ "$run_mode" != "silent" ]] && msg_ok "Xray 核心已成功启动并设置为开机自启！(监听: ${listen_summary})"
    else
        msg_err "Xray 配置文件测试失败，请执行 xray run -test -c /usr/local/etc/xray/config.json 排查。"
        exit 1
    fi
}

# ── 5.5 Hysteria2 UDP 缓冲区下限保护 (与 tcpfit 100% 兼容)、端口跳跃与协议管理 ──
# 仅在系统 rmem_max/wmem_max < 8MB 时写入低优先级 50-nodewizard-udp.conf，绝不覆盖 tcpfit 的 99- 调优值
ensure_udp_buffer_floor() {
    local mode="${1:-verbose}"
    local floor_bytes=8388608 # 8 MB
    local cur_rmem cur_wmem
    cur_rmem=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "0")
    cur_wmem=$(sysctl -n net.core.wmem_max 2>/dev/null || echo "0")
    [[ "$cur_rmem" =~ ^[0-9]+$ ]] || cur_rmem=0
    [[ "$cur_wmem" =~ ^[0-9]+$ ]] || cur_wmem=0

    if (( cur_rmem >= floor_bytes && cur_wmem >= floor_bytes )); then
        [[ "$mode" != "silent" ]] && msg_ok "内核 UDP 缓冲区已达标 (rmem_max=${cur_rmem}, wmem_max=${cur_wmem} >= 8MB)，完整保留现有/tcpfit 调优值。"
        return 0
    fi

    local target_rmem=$(( cur_rmem > floor_bytes ? cur_rmem : floor_bytes ))
    local target_wmem=$(( cur_wmem > floor_bytes ? cur_wmem : floor_bytes ))
    local udp_sysctl_file="${SYSCTL_UDP_CONF:-/etc/sysctl.d/50-nodewizard-udp.conf}"
    cat <<EOF > "$udp_sysctl_file"
# NodeWizard Hysteria2 UDP minimum buffer floor (low priority 50- so tcpfit 99- always takes precedence)
net.core.rmem_max = ${target_rmem}
net.core.wmem_max = ${target_wmem}
EOF
    sysctl -w net.core.rmem_max="$target_rmem" net.core.wmem_max="$target_wmem" >/dev/null 2>&1 || true
    [[ "$mode" != "silent" ]] && msg_ok "已补齐 Hysteria2 UDP 缓冲区最低下限至 8MB (${udp_sysctl_file}，与 tcpfit 无冲突)"
    return 0
}

# 独立 nftables 表实现 UDP 端口跳跃 (持久化 systemd oneshot，不干扰 UFW 规则链)
setup_hy2_port_hopping() {
    local hop_range="$1" # 形如 20000-50000
    local target_port="${2:-443}"
    local mode="${3:-verbose}"

    if ! [[ "$hop_range" =~ ^([0-9]+)-([0-9]+)$ ]]; then
        msg_warn "端口跳跃范围格式无效 (${hop_range})，须形如 20000-50000。"
        return 1
    fi
    local start_p="${BASH_REMATCH[1]}"
    local end_p="${BASH_REMATCH[2]}"
    if (( start_p < 1024 || end_p > 65535 || start_p >= end_p )); then
        msg_warn "端口跳跃范围越界 (${start_p}-${end_p})，须在 1024-65535 且起始小于结束。"
        return 1
    fi

    if ! command -v nft >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq >/dev/null 2>&1 || true
        apt-get install -y -qq nftables >/dev/null 2>&1 || true
    fi
    if ! command -v nft >/dev/null 2>&1; then
        msg_warn "未检测到 nft 命令且安装失败，无法启用 nftables UDP 端口跳跃。"
        return 1
    fi

    # 先清空可能存在的旧表再原子加载测试
    nft delete table inet nodewizard_hy2 >/dev/null 2>&1 || true
    if ! nft -f - <<EOF >/dev/null 2>&1
table inet nodewizard_hy2 {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        udp dport ${start_p}-${end_p} redirect to :${target_port}
    }
}
EOF
    then
        msg_warn "nftables 端口跳跃规则加载失败 (可能容器内核缺少 nft_nat 模块)。"
        return 1
    fi

    # 写入干净的可重启加载脚本与 systemd oneshot 服务，确保重启后自动生效
    mkdir -p /etc/nftables.d
    cat <<EOF > "$HY2_NFT_FILE"
#!/usr/sbin/nft -f
table inet nodewizard_hy2 {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        udp dport ${start_p}-${end_p} redirect to :${target_port}
    }
}
EOF
    chmod 755 "$HY2_NFT_FILE"

    cat <<EOF > "$HY2_HOP_SERVICE"
[Unit]
Description=NodeWizard Hysteria2 UDP Port Hopping (nftables)
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStartPre=-/usr/sbin/nft delete table inet nodewizard_hy2
ExecStart=/usr/sbin/nft -f ${HY2_NFT_FILE}
ExecStop=-/usr/sbin/nft delete table inet nodewizard_hy2

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable nodewizard-hy2-hop.service >/dev/null 2>&1 || true

    # UFW 放行跳跃端口段
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qw "active"; then
        ufw allow "${start_p}:${end_p}/udp" comment 'Xray Hysteria2 Hop' >/dev/null 2>&1 || true
    fi

    [[ "$mode" != "silent" ]] && msg_ok "nftables UDP 端口跳跃已生效并持久化: ${BOLD}${GREEN}${start_p}-${end_p}/udp -> :${target_port}${NC}"
    return 0
}

clear_hy2_port_hopping() {
    local old_range
    old_range=$(state_get "hy2_hop_range" "")
    if command -v nft >/dev/null 2>&1; then
        nft delete table inet nodewizard_hy2 >/dev/null 2>&1 || true
    fi
    if [[ -f "$HY2_HOP_SERVICE" ]]; then
        systemctl disable --now nodewizard-hy2-hop.service >/dev/null 2>&1 || true
        rm -f "$HY2_HOP_SERVICE"
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    rm -f "$HY2_NFT_FILE" 2>/dev/null || true
    if [[ -n "$old_range" && "$old_range" =~ ^([0-9]+)-([0-9]+)$ ]] && command -v ufw >/dev/null 2>&1; then
        ufw delete allow "${BASH_REMATCH[1]}:${BASH_REMATCH[2]}/udp" >/dev/null 2>&1 || true
    fi
    state_set "hy2_hop_range" ""
}

# 交互式启用/重配 Xray 原生 Hysteria2 核心流程
configure_hysteria2_interactive() {
    local call_mode="${1:-menu}"
    if [[ ! -f /usr/local/etc/xray/config.json ]]; then
        msg_err "尚未部署 Xray 核心，请先在主菜单选择 [1] 或 [4] 完成基础 Xray 部署。"
        [[ "$call_mode" != "deploy" ]] && read -rp "按回车键返回..." _
        return 1
    fi

    local cur_port cur_obfs cur_up cur_hop
    cur_port=$(state_get "hy2_port" "443")
    cur_obfs=$(state_get "hy2_obfs_pass" "")
    cur_up=$(state_get "hy2_up_mbps" "0")
    cur_hop=$(state_get "hy2_hop_range" "")

    # Step 1: 准备 ACME 真证书 (默认复用已绑定的直连子域名，不需新域名)
    if ! setup_tls_certificate "false"; then
        msg_err "未获得有效 TLS 真证书，已中止启用 Hysteria2。"
        [[ "$call_mode" != "deploy" ]] && read -rp "按回车键继续..." _
        return 1
    fi

    local cert_dom default_sni
    cert_dom=$(get_cert_primary_domain)
    default_sni=$(state_get "domain_dir" "$cert_dom")
    if [[ -z "$default_sni" ]] || is_valid_ipv4 "$default_sni"; then
        default_sni="${cert_dom#\*.}"
    fi

    echo ""
    read -rp "请输入 Hysteria2 客户端连接域名/SNI [直接回车默认: ${default_sni}]: " in_hy_sni
    local new_sni="${in_hy_sni:-$default_sni}"
    new_sni=$(printf '%s' "$new_sni" | tr -d '[:space:]')
    # 若尚未记录 domain_dir，顺便同步持久化
    if [[ -z "$(state_get domain_dir "")" ]] || is_valid_ipv4 "$(state_get domain_dir "")"; then
        state_set "domain_dir" "$new_sni"
    fi

    read -rp "请输入 Hysteria2 监听 UDP 端口 [直接回车默认 ${cur_port}，与 VLESS 443/tcp 共存无冲突]: " in_hy_port
    local new_port="${in_hy_port:-$cur_port}"
    if ! [[ "$new_port" =~ ^[0-9]+$ ]] || (( new_port < 1 || new_port > 65535 )); then
        msg_warn "端口无效，回退使用 443。"
        new_port="443"
    fi

    # 密码复用或自动生成高熵随机密码
    local prev_pass new_pass=""
    prev_pass=$(state_get "hy2_pass" "")
    if [[ -n "$prev_pass" ]]; then
        read -rp "检测到已有 Hysteria2 认证密码，是否保留？[Y/n] (默认 Y): " keep_hpw
        keep_hpw=${keep_hpw:-Y}
        [[ "$keep_hpw" =~ ^[Yy]$ ]] && new_pass="$prev_pass"
    fi
    if [[ -z "$new_pass" ]]; then
        new_pass=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)
        msg_ok "已生成全新高安全 Hysteria2 认证密码"
    fi

    # 可选 Salamander 混淆
    echo ""
    read -rp "是否开启 Salamander UDP 流量混淆 (防 QUIC 指纹识别，略微增加 CPU)？[y/N] (默认 N): " en_obfs
    local new_obfs=""
    if [[ "$en_obfs" =~ ^[Yy]$ ]]; then
        new_obfs="${cur_obfs:-$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)}"
        msg_ok "已启用 Salamander 混淆"
    fi

    # 可选服务端 Brutal 带宽上限 (0 = 走自适应 BBR)
    echo ""
    echo -e "${YELLOW}💡 带宽设置说明: 留空或填 0 表示使用自适应 BBR (最省心)；如需启用 Brutal 拥塞控制，可填写服务器实际带宽上限 (Mbps)。${NC}"
    read -rp "服务端下行/上传 Brutal 带宽上限 (Mbps，直接回车默认 ${cur_up:-0}): " in_bw
    local new_up="${in_bw:-${cur_up:-0}}"
    [[ "$new_up" =~ ^[0-9]+$ ]] || new_up="0"
    local new_down="$new_up"

    # 可选 nftables UDP 端口跳跃 (防运营商单端口 UDP QoS)
    echo ""
    read -rp "是否开启 nftables UDP 端口跳跃 (默认 20000-50000/udp -> :${new_port}，对抗运营商 UDP 限速)？[y/N] (默认 N): " en_hop
    local new_hop=""
    if [[ "$en_hop" =~ ^[Yy]$ ]]; then
        local def_hop="${cur_hop:-20000-50000}"
        read -rp "请输入跳跃端口范围 [直接回车默认 ${def_hop}]: " in_hop
        new_hop="${in_hop:-$def_hop}"
        new_hop=$(printf '%s' "$new_hop" | tr -d '[:space:]')
    fi

    # 持久化配置并应用
    state_set "hy2_enabled" "true"
    state_set "hy2_port" "$new_port"
    state_set "hy2_sni" "$new_sni"
    state_set "hy2_pass" "$new_pass"
    state_set "hy2_obfs_pass" "$new_obfs"
    state_set "hy2_up_mbps" "$new_up"
    state_set "hy2_down_mbps" "$new_down"

    # 若端口变化则清理旧 UFW UDP 规则
    if [[ "$cur_port" != "$new_port" ]] && command -v ufw >/dev/null 2>&1; then
        ufw delete allow "${cur_port}/udp" >/dev/null 2>&1 || true
    fi

    ensure_udp_buffer_floor "verbose"

    if [[ -n "$new_hop" ]]; then
        clear_hy2_port_hopping
        if setup_hy2_port_hopping "$new_hop" "$new_port" "verbose"; then
            state_set "hy2_hop_range" "$new_hop"
        fi
    else
        clear_hy2_port_hopping
    fi

    msg_info "正在通过纯 jq 热更新 Xray 配置并启动 Hysteria2 入站..."
    IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "migrate"
    echo ""
    msg_ok "Xray 原生 Hysteria2 已上线！(与 VLESS-Reality 共享同一 Xray 进程、WARP 与 IPv6 治理)"
    echo -e "${YELLOW}⚠️ 别忘了在云服务商安全组放行 ${BOLD}${new_port}/udp${NC}${new_hop:+ 以及 ${BOLD}${new_hop}/udp${NC}}${YELLOW}！输入 ${GREEN}nw link${YELLOW} 即可复制最新双协议配置。${NC}"
    if [[ "$call_mode" == "menu" ]]; then
        read -rp "按回车键查看最新客户端配置，或输入 n 返回: " show_lnk
        if [[ ! "$show_lnk" =~ ^[Nn]$ ]]; then
            view_client_configs "menu"
        fi
    fi
    return 0
}

# 交互式开启/配置/关闭 Xray 原生 Hysteria2 (nw hy2)
manage_hysteria2_menu() {
    local call_mode="${1:-menu}"
    while true; do
        print_banner
        local cur_en cur_port cur_sni cur_obfs cur_up cur_down cur_hop
        cur_en=$(state_get "hy2_enabled" "false")
        cur_port=$(state_get "hy2_port" "443")
        cur_sni=$(state_get "hy2_sni" "$(get_cert_primary_domain)")
        cur_obfs=$(state_get "hy2_obfs_pass" "")
        cur_up=$(state_get "hy2_up_mbps" "0")
        cur_down=$(state_get "hy2_down_mbps" "0")
        cur_hop=$(state_get "hy2_hop_range" "")

        echo -e "${BOLD}${CYAN}⚡【Xray 原生 Hysteria2 (UDP/QUIC) 协议管理中心】${NC}\n"
        if [[ "$cur_en" == "true" ]]; then
            echo -e "  * 当前状态       : ${BOLD}${GREEN}已启用 (Active)${NC} (与 VLESS-Reality 共享同一 Xray 进程与分流/WARP/IPv6 策略)"
            echo -e "  * 监听端口       : ${BOLD}${CYAN}${cur_port}/udp${NC}${cur_hop:+ (端口跳跃: ${GREEN}${cur_hop}/udp${NC})}"
            echo -e "  * TLS 域名 (SNI) : ${BOLD}${cur_sni:-未设置}${NC}"
            echo -e "  * Salamander 混淆: $( [[ -n "$cur_obfs" ]] && echo -e "${GREEN}已开启${NC}" || echo "未开启 (原生 QUIC)" )"
            echo -e "  * Brutal 带宽上限: $( (( cur_up > 0 || cur_down > 0 )) && echo "上行 ${cur_up} Mbps / 下行 ${cur_down} Mbps" || echo "自适应 BBR (不限速)" )"
        else
            echo -e "  * 当前状态       : ${YELLOW}未启用${NC}"
            echo -e "  * 说明           : 使用 Xray-core v26.3.27+ 原生 Hysteria2 入站，默认复用 443/udp，零额外进程。"
        fi
        echo ""
        echo -e "请选择操作："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🚀 启用 / 重新配置 Xray 原生 Hysteria2 (自动引导 ACME 真证书)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${RED}🛑 关闭并清理 Hysteria2 入站与端口跳跃规则 (保留 VLESS-Reality 不受影响)${NC}"
        echo -e "  ${BOLD}[0]${NC} 返回上级菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-2] (默认 1): " hy_opt
        hy_opt=${hy_opt:-1}

        case "$hy_opt" in
            1)
                configure_hysteria2_interactive "$call_mode" || true
                [[ "$call_mode" == "cli" ]] && return 0
                ;;
            2)
                local old_hp
                old_hp=$(state_get "hy2_port" "443")
                clear_hy2_port_hopping
                if command -v ufw >/dev/null 2>&1; then
                    ufw delete allow "${old_hp}/udp" >/dev/null 2>&1 || true
                fi
                state_set "hy2_enabled" "false"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "silent"
                fi
                msg_ok "Hysteria2 入站与端口跳跃规则已关闭并清理 (VLESS-Reality 保持正常运行)。"
                sleep 2
                [[ "$call_mode" == "cli" ]] && return 0
                ;;
            0)
                return 0
                ;;
            *)
                msg_warn "输入无效，请重新选择。"
                sleep 1
                ;;
        esac
    done
}

# 交互式启用/重配 VLESS + XHTTP 入站 (支持 Cloudflare CDN 急救保底 / Reality 备用)
configure_xhttp_interactive() {
    local call_mode="${1:-menu}"
    if [[ ! -f /usr/local/etc/xray/config.json ]]; then
        msg_err "尚未部署 Xray 核心，请先在主菜单选择 [1] 或 [4] 完成基础 Xray 部署。"
        [[ "$call_mode" != "deploy" ]] && read -rp "按回车键返回..." _
        return 1
    fi

    local main_port cur_mode cur_port cur_host cur_path
    main_port=$(jq -r '.inbounds[0].port // 443' /usr/local/etc/xray/config.json 2>/dev/null || state_get "xray_port" "443")
    cur_mode=$(state_get "xhttp_mode" "cdn")
    cur_port=$(state_get "xhttp_port" "8443")
    cur_host=$(state_get "xhttp_host" "")
    cur_path=$(state_get "xhttp_path" "")

    echo ""
    echo -e "${BOLD}${CYAN}🌐【VLESS + XHTTP (SplitHTTP) 模式选择】${NC}"
    echo -e "  ${BOLD}[1]${NC} ${GREEN}☁️ Cloudflare CDN 急救保底模式 (TLS 真证书 + 小黄云) [推荐]${NC}"
    echo -e "      * 绑定独立小黄云子域名 (如 us1-cdn.yourdomain.com)，默认 8443/tcp (CF 原生 HTTPS 代理端口，免 Origin Rules)"
    echo -e "      * 即使 VPS 原生 IP 被阻断，仍可通过 Cloudflare CDN 回源急救连回，严格 Full (strict) 校验"
    echo -e "  ${BOLD}[2]${NC} ${CYAN}🛡️ XHTTP + Reality 直连备用模式 [免域名/免证书]${NC}"
    echo -e "      * 直接复用现有 Reality 密钥对与灰云直连域名，作为 TCP-Vision 之外的 HTTP/2 传输备用通道"
    echo ""
    local def_mopt="1"
    [[ "$cur_mode" == "reality" ]] && def_mopt="2"
    read -rp "请选择 XHTTP 运行模式 [1-2] (默认 ${def_mopt}): " xh_mopt
    xh_mopt=${xh_mopt:-$def_mopt}

    local new_mode="cdn"
    [[ "$xh_mopt" == "2" ]] && new_mode="reality"

    local new_host=""
    if [[ "$new_mode" == "cdn" ]]; then
        # 智能推导建议的 CDN 子域名 (若直连域名形如 xxx-dir.domain.com，自动建议 xxx-cdn.domain.com)
        local def_host="$cur_host"
        if [[ -z "$def_host" ]]; then
            local saved_dir
            saved_dir=$(state_get "domain_dir" "")
            if [[ "$saved_dir" == *-dir.* ]]; then
                def_host="${saved_dir/-dir./-cdn.}"
            fi
        fi

        echo ""
        echo -e "${YELLOW}💡 重要提醒: 请使用【独立子域名】开启 Cloudflare 小黄云 (Proxied)，切勿把原直连子域名 (xxx-dir) 改成小黄云！${NC}"
        while true; do
            if [[ -n "$def_host" ]]; then
                read -rp "请输入用于 Cloudflare CDN 回源的子域名 [直接回车默认: ${def_host}]: " in_xhost
                new_host="${in_xhost:-$def_host}"
            else
                read -rp "请输入用于 Cloudflare CDN 回源的子域名 (如 us1-cdn.yourdomain.com): " new_host
            fi
            new_host=$(printf '%s' "$new_host" | tr -d '[:space:]')
            if [[ -z "$new_host" ]] || is_valid_ipv4 "$new_host" || ! [[ "$new_host" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
                msg_warn "请输入合法的 CDN 子域名 (不能为纯 IP 或泛域名)。"
                continue
            fi
            break
        done

        # 自动检查现有真证书 SAN / 泛域名是否覆盖该 CDN 域名；若未覆盖则引导 DNS-01 一证通吃合并签发
        if ! setup_tls_certificate "false" "$new_host"; then
            msg_err "未获得覆盖 ${new_host} 的有效 TLS 真证书，已中止启用 VLESS-XHTTP (CDN 模式)。"
            [[ "$call_mode" != "deploy" ]] && read -rp "按回车键继续..." _
            return 1
        fi
        if ! cert_covers_domain "$new_host"; then
            local cur_sans_chk
            cur_sans_chk=$(get_cert_san_list)
            msg_err "当前已部署证书 SAN (${cur_sans_chk:-未知}) 仍未覆盖 ${new_host}，Cloudflare Full (strict) 回源将报 526！已中止启用，请运行 nw cert 重新合并签发。"
            [[ "$call_mode" != "deploy" ]] && read -rp "按回车键继续..." _
            return 1
        fi
    fi

    # 监听端口校验 (默认 8443，必须与主力 VLESS-Reality 端口错开)
    local def_xport="$cur_port"
    [[ "$def_xport" == "$main_port" ]] && def_xport="8443"
    local new_port=""
    echo ""
    if [[ "$new_mode" == "cdn" ]]; then
        echo -e "${YELLOW}💡 Cloudflare 免 Origin Rules 原生支持的 HTTPS 端口: ${CYAN}2053 / 2083 / 2087 / 2096 / 8443${NC}${YELLOW} (推荐保持 8443)${NC}"
    fi
    while true; do
        read -rp "请输入 VLESS-XHTTP 监听 TCP 端口 [直接回车默认 ${def_xport}，不可与主力端口 ${main_port} 相同]: " in_xport
        new_port="${in_xport:-$def_xport}"
        if ! [[ "$new_port" =~ ^[0-9]+$ ]] || (( new_port < 1 || new_port > 65535 )); then
            msg_warn "端口号无效，请输入 1-65535。"
            continue
        fi
        if [[ "$new_port" == "$main_port" ]]; then
            msg_warn "端口 ${new_port}/tcp 已被主力 VLESS-Reality 占用，请换一个独立端口 (如 8443)！"
            continue
        fi
        break
    done

    # 随机高熵 Path (默认保留已有 Path，首次自动生成防扫描路径)
    local def_path="$cur_path"
    [[ -z "$def_path" ]] && def_path="/$(openssl rand -hex 6)"
    read -rp "请输入 XHTTP 伪装路径 Path [直接回车默认 ${def_path}]: " in_xpath
    local new_path="${in_xpath:-$def_path}"
    new_path=$(printf '%s' "$new_path" | tr -d '[:space:]')
    [[ "$new_path" != /* ]] && new_path="/${new_path}"

    # 持久化配置并热应用
    state_set "xhttp_enabled" "true"
    state_set "xhttp_mode" "$new_mode"
    state_set "xhttp_port" "$new_port"
    state_set "xhttp_host" "$new_host"
    state_set "xhttp_path" "$new_path"

    # 若端口变更则清理旧 UFW TCP 规则
    if [[ "$cur_port" != "$new_port" && "$cur_port" != "$main_port" ]] && command -v ufw >/dev/null 2>&1; then
        ufw delete allow "${cur_port}/tcp" >/dev/null 2>&1 || true
    fi

    msg_info "正在通过纯 jq 热更新 Xray 配置并启动 VLESS-XHTTP 入站..."
    IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "migrate"
    echo ""
    msg_ok "VLESS + XHTTP 入站已上线！(监听: ${new_port}/tcp | 模式: ${new_mode} | Path: ${new_path})"
    echo -e "${YELLOW}⚠️ 上线核验提醒：${NC}"
    echo -e "   1. 请在云服务商安全组放行 ${BOLD}${GREEN}${new_port}/tcp${NC}。"
    if [[ "$new_mode" == "cdn" ]]; then
        local probe_path="${new_path%/}/"
        echo -e "   2. Cloudflare DNS: 为 ${BOLD}${CYAN}${new_host}${NC} 添加 A 记录指向 ${SERVER_IP} 并开启 ${BOLD}${YELLOW}小黄云 (Proxied)${NC}。"
        echo -e "   3. Cloudflare SSL/TLS: 加密模式保持 ${BOLD}${GREEN}Full (strict)${NC} (完全严格)，切勿使用 Flexible。"
        echo -e "   4. Cloudflare Zero Trust: 若根域名配置了 Access 泛域名保护 (*.主域名)，请务必为 ${BOLD}${CYAN}${new_host}${NC} 添加 ${BOLD}${YELLOW}Bypass (Everyone)${NC}，否则代理请求会被 302 重定向拦截。"
        echo -e "   5. 回源验收命令: 本地执行 ${BOLD}${GREEN}curl -sI \"https://${new_host}:${new_port}${probe_path}\"${NC}，返回 ${BOLD}400${NC} 即表示 Cloudflare -> Xray 全链路贯通 (客户端直连 ${new_host}:${new_port}，免 Origin Rules)。"
    fi
    if [[ "$call_mode" == "menu" ]]; then
        read -rp "按回车键查看最新客户端配置，或输入 n 返回: " show_lnk
        if [[ ! "$show_lnk" =~ ^[Nn]$ ]]; then
            view_client_configs "menu"
        fi
    fi
    return 0
}

# 交互式开启/配置/关闭 VLESS + XHTTP (nw xhttp)
manage_xhttp_menu() {
    local call_mode="${1:-menu}"
    while true; do
        print_banner
        local cur_en cur_mode cur_port cur_host cur_path
        cur_en=$(state_get "xhttp_enabled" "false")
        cur_mode=$(state_get "xhttp_mode" "cdn")
        cur_port=$(state_get "xhttp_port" "8443")
        cur_host=$(state_get "xhttp_host" "")
        cur_path=$(state_get "xhttp_path" "/xhttp")

        echo -e "${BOLD}${CYAN}🌐【VLESS + XHTTP (SplitHTTP) 扩展入站管理中心】${NC}\n"
        if [[ "$cur_en" == "true" ]]; then
            echo -e "  * 当前状态   : ${BOLD}${GREEN}已启用 (Active)${NC} (与 VLESS-Reality / Hysteria2 共享同一 Xray 进程与分流矩阵)"
            echo -e "  * 运行模式   : $( [[ "$cur_mode" == "reality" ]] && echo -e "${CYAN}Reality 直连备用${NC}" || echo -e "${GREEN}Cloudflare CDN 急救保底 (Full strict)${NC}" )"
            echo -e "  * 监听端口   : ${BOLD}${CYAN}${cur_port}/tcp${NC}"
            [[ -n "$cur_host" ]] && echo -e "  * CDN 域名   : ${BOLD}${CYAN}${cur_host}${NC}"
            echo -e "  * 请求 Path  : ${BOLD}${cur_path}${NC}"
        else
            echo -e "  * 当前状态   : ${YELLOW}未启用${NC}"
            echo -e "  * 说明       : 支持 Cloudflare 小黄云 CDN 急救通道 (8443/tcp) 与 XHTTP-Reality 双模式，IP 受阻时秒切保底。"
        fi
        echo ""
        echo -e "请选择操作："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🚀 启用 / 重新配置 VLESS + XHTTP (Cloudflare CDN 急救 / Reality 备用)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${RED}🛑 关闭并清理 VLESS + XHTTP 入站与 UFW 规则 (保留 VLESS-Reality 与 Hysteria2)${NC}"
        echo -e "  ${BOLD}[0]${NC} 返回上级菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-2] (默认 1): " xh_opt
        xh_opt=${xh_opt:-1}

        case "$xh_opt" in
            1)
                configure_xhttp_interactive "$call_mode" || true
                [[ "$call_mode" == "cli" ]] && return 0
                ;;
            2)
                local old_xp main_p
                old_xp=$(state_get "xhttp_port" "8443")
                main_p=$(state_get "xray_port" "443")
                if [[ "$old_xp" != "$main_p" ]] && command -v ufw >/dev/null 2>&1; then
                    ufw delete allow "${old_xp}/tcp" >/dev/null 2>&1 || true
                fi
                state_set "xhttp_enabled" "false"
                if [[ -f /usr/local/etc/xray/config.json ]]; then
                    IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "silent"
                fi
                msg_ok "VLESS + XHTTP 入站已关闭并清理 (主力 VLESS-Reality 与 Hysteria2 保持正常运行)。"
                sleep 2
                [[ "$call_mode" == "cli" ]] && return 0
                ;;
            0)
                return 0
                ;;
            *)
                msg_warn "输入无效，请重新选择。"
                sleep 1
                ;;
        esac
    done
}

# 主菜单 [9] 多协议扩展与真证书管理聚合入口 (Hysteria2 + VLESS-XHTTP + ACME 真证书)
manage_protocols_menu() {
    while true; do
        print_banner
        local hy2_badge xhttp_badge cert_badge
        if [[ "$(state_get hy2_enabled false)" == "true" ]]; then
            hy2_badge="${GREEN}已启用 ($(state_get hy2_port 443)/udp)${NC}"
        else
            hy2_badge="${YELLOW}未启用${NC}"
        fi
        if [[ "$(state_get xhttp_enabled false)" == "true" ]]; then
            local xm xp
            xm=$(state_get "xhttp_mode" "cdn")
            xp=$(state_get "xhttp_port" "8443")
            xhttp_badge="${GREEN}已启用 (${xp}/tcp | ${xm})${NC}"
        else
            xhttp_badge="${YELLOW}未启用${NC}"
        fi
        if has_valid_tls_cert; then
            cert_badge="${GREEN}有效 ($(get_cert_primary_domain) / 剩余 $(get_cert_days_left) 天)${NC}"
        else
            cert_badge="${YELLOW}未签发${NC}"
        fi
        echo -e "${BOLD}${CYAN}🚀【多协议扩展与 ACME 真证书管理中心 (方案 A · 纯 Xray 单核)】${NC}\n"
        echo -e "  * 主力协议 VLESS-Reality : ${BOLD}${GREEN}运行于 $(state_get xray_port 443)/tcp${NC}"
        echo -e "  * 扩展协议 Hysteria2     : ${hy2_badge}"
        echo -e "  * 急救协议 VLESS-XHTTP   : ${xhttp_badge}"
        echo -e "  * ACME 真证书状态        : ${cert_badge}\n"
        echo -e "请选择操作："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}⚡ 管理 Xray 原生 Hysteria2 (443/udp + 可选 Salamander 混淆 / 端口跳跃)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${CYAN}🌐 管理 VLESS + XHTTP (8443/tcp Cloudflare CDN 急救通道 / Reality 备用)${NC}"
        echo -e "  ${BOLD}[3]${NC} ${YELLOW}🔐 管理 ACME 真证书 (Cloudflare API DNS-01 首选 / HTTP-01 备用 / 自动续签)${NC}"
        echo -e "  ${BOLD}[0]${NC} 返回上级主菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-3] (默认 1): " p_opt
        p_opt=${p_opt:-1}
        case "$p_opt" in
            1) manage_hysteria2_menu "menu" ;;
            2) manage_xhttp_menu "menu" ;;
            3) manage_cert_menu "menu" ;;
            0) return ;;
            *) msg_warn "输入无效，请重新选择。"; sleep 1 ;;
        esac
    done
}
