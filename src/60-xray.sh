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

# 纯 jq 结构化构建 Xray 生产级 config.json (告别脆弱文本拼接，为 v2.7 多协议入站扩展铺路)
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
            inbounds: [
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
            ],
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

    init_tmp_dir
    local tmp_cfg="${NW_TMP_DIR}/xray_config.json"
    if ! build_xray_config_json \
        "$tmp_cfg" "$access_log_val" "$dns_query_strat" "$XRAY_PORT" "$VLESS_UUID" \
        "$REALITY_TARGET" "$REALITY_SNI" "$REALITY_PRIV_KEY" "$REALITY_SHORT_ID" \
        "$freedom_dom_strat" "$has_warp" "$warp_priv" "$warp_v4" "$warp_v6" \
        "$warp_peer_pub" "$warp_endpoint" "$warp_reserved" "$warp_dom_strat" "${IPV6_STRATEGY:-1}" \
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
        [[ "$run_mode" != "silent" ]] && msg_ok "Xray 核心已成功启动并设置为开机自启！(监听端口: ${XRAY_PORT}/tcp)"
    else
        msg_err "Xray 配置文件测试失败，请执行 xray run -test -c /usr/local/etc/xray/config.json 排查。"
        exit 1
    fi
}
