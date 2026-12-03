# ── 3. 配置巡检看板、客户端订阅渲染引擎与节点域名/别名管理 ────────────────────
audit_node_status() {
    print_banner
    echo -e "${BOLD}${CYAN}🔍【当前节点系统与服务配置巡检看板】${NC}\n"

    # 1. 基础系统与网络画像
    echo -e "${BOLD}${BLUE}1. 系统与网络画像${NC}"
    echo -e "  操作系统发行版    : ${BOLD}${OS_NAME} ${OS_VER}${NC} ($(uname -m))"
    echo -e "  系统内核版本      : $(uname -r)"
    echo -e "  节点公网 IPv4     : ${BOLD}${CYAN}${SERVER_IP}${NC}"
    if [[ -n "$NODE_IPV6" ]]; then
        echo -e "  节点公网 IPv6     : ${BOLD}${MAGENTA}${NODE_IPV6}${NC} (双栈就绪)"
    else
        echo -e "  节点公网 IPv6     : 未分配 (纯 IPv4 机器)"
    fi
    echo -e "  物理归属地        : ${BOLD}${NODE_FLAG} ${NODE_COUNTRY} - ${NODE_CITY}${NC} (${NODE_ISP})"
    local current_dns
    current_dns=$(grep -E '^nameserver ' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | awk '!seen[$0]++' | tr '\n' ' ' || echo "未知")
    echo -e "  系统 DNS 服务器   : ${current_dns}"

    # 2. 账户与 SSH 状态 (优先以 sshd -T 实际生效配置为准)
    echo -e "\n${BOLD}${BLUE}2. 运维账户与 SSH 安全防线${NC}"
    local existing_sudoers=($(detect_existing_sudoers))
    if [[ ${#existing_sudoers[@]} -gt 0 ]]; then
        echo -e "  已有 sudo 运维用户 : ${BOLD}${GREEN}${existing_sudoers[*]}${NC}"
    else
        echo -e "  已有 sudo 运维用户 : ${YELLOW}暂无非 root sudoer (仅 root 存在)${NC}"
    fi

    local current_ssh_port
    current_ssh_port=$(get_current_ssh_port)
    if [[ "$current_ssh_port" -gt 30000 ]]; then
        echo -e "  当前 SSH 监听端口  : ${BOLD}${GREEN}${current_ssh_port}${NC} [安全高位端口 (>30000)]"
    else
        echo -e "  当前 SSH 监听端口  : ${BOLD}${YELLOW}${current_ssh_port}${NC} [非高位端口 (<=30000)，易遭爆破]"
    fi

    local eff_root eff_pwd
    eff_root=$(get_effective_sshd_opt "permitrootlogin")
    eff_pwd=$(get_effective_sshd_opt "passwordauthentication")

    local root_login="${YELLOW}允许 (${eff_root:-未加固})${NC}"
    if [[ "$eff_root" == "no" ]]; then
        root_login="${BOLD}${GREEN}已禁用 (安全)${NC}"
    elif [[ -z "$eff_root" ]] && grep -RhE "^[[:space:]]*PermitRootLogin[[:space:]]+no" /etc/ssh/sshd_config.d/ /etc/ssh/sshd_config 2>/dev/null | head -n1 | grep -qi "no"; then
        root_login="${BOLD}${GREEN}已禁用 (安全)${NC}"
    fi
    echo -e "  Root 直接登录     : ${root_login}"

    local pwd_auth="${YELLOW}允许 (${eff_pwd:-未加固})${NC}"
    if [[ "$eff_pwd" == "no" ]]; then
        pwd_auth="${BOLD}${GREEN}已禁用/仅限密钥 (安全)${NC}"
    elif [[ -z "$eff_pwd" ]] && grep -RhE "^[[:space:]]*PasswordAuthentication[[:space:]]+no" /etc/ssh/sshd_config.d/ /etc/ssh/sshd_config 2>/dev/null | head -n1 | grep -qi "no"; then
        pwd_auth="${BOLD}${GREEN}已禁用/仅限密钥 (安全)${NC}"
    fi
    echo -e "  密码认证登录      : ${pwd_auth}"

    # 3. 防火墙、防暴破与自动安全更新
    echo -e "\n${BOLD}${BLUE}3. 防火墙与自动防御状态${NC}"
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -qw "active"; then
        echo -e "  UFW 防火墙状态    : ${BOLD}${GREEN}运行中 (Active)${NC}"
        local ufw_ports
        ufw_ports=$(ufw status 2>/dev/null | grep -E 'ALLOW' | awk '{print $1}' | awk '!seen[$0]++' | tr '\n' ' ' || echo "无")
        echo -e "  UFW 已放行规则    : ${ufw_ports}"
    else
        echo -e "  UFW 防火墙状态    : ${YELLOW}未启用或未安装${NC}"
    fi

    if systemctl is-active fail2ban >/dev/null 2>&1; then
        local f2b_banned=""
        f2b_banned=$(fail2ban-client status sshd 2>/dev/null | awk -F':' '/Currently banned/{gsub(/[[:space:]]/,"",$2); print $2}' || echo "")
        if [[ -n "$f2b_banned" ]]; then
            echo -e "  Fail2ban 防护     : ${BOLD}${GREEN}运行中 (Active)${NC} (当前封禁 IP 数: ${f2b_banned})"
        else
            echo -e "  Fail2ban 防护     : ${BOLD}${GREEN}运行中 (Active)${NC}"
        fi
    else
        echo -e "  Fail2ban 防护     : ${YELLOW}未激活${NC}"
    fi

    if [[ -f /etc/apt/apt.conf.d/20auto-upgrades ]] && grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null; then
        echo -e "  无人值守安全更新  : ${BOLD}${GREEN}已启用 (unattended-upgrades)${NC}"
    else
        echo -e "  无人值守安全更新  : ${YELLOW}未启用 (可运行 nw patch 补齐)${NC}"
    fi

    # 4. 内核与网络调度
    echo -e "\n${BOLD}${BLUE}4. 内核网络与内存状态${NC}"
    local cc
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "未知")
    if [[ "$cc" == "bbr" ]]; then
        echo -e "  TCP 拥塞控制算法  : ${BOLD}${GREEN}BBR (已开启)${NC}"
    else
        echo -e "  TCP 拥塞控制算法  : ${YELLOW}${cc} (推荐调优为 BBR)${NC}"
    fi

    local swap_total
    swap_total=$(free -h 2>/dev/null | grep -i swap | awk '{print $2}' || echo "0")
    echo -e "  当前虚拟内存 Swap : ${swap_total}"

    local sys_v6_dis
    sys_v6_dis=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo "0")
    if [[ "$sys_v6_dis" == "1" ]]; then
        echo -e "  系统内核 IPv6 开关: ${BOLD}${RED}已在系统内核全局禁用 (disable_ipv6=1，绝无泄漏)${NC}"
    else
        echo -e "  系统内核 IPv6 开关: ${BOLD}${GREEN}正常启用 (内核协议栈活跃)${NC}"
    fi

    local mptcp_en
    mptcp_en=$(sysctl -n net.mptcp.enabled 2>/dev/null || echo "0")
    if [[ "$mptcp_en" == "0" ]]; then
        echo -e "  内核 MPTCP 状态   : ${BOLD}${GREEN}已禁用 (net.mptcp.enabled=0，已封堵内核 MPTCP 漏洞)${NC}"
    else
        echo -e "  内核 MPTCP 状态   : ${YELLOW}启用中 (建议运行 nw patch 加固)${NC}"
    fi

    # 5. Xray 代理核心与分流矩阵
    echo -e "\n${BOLD}${BLUE}5. Xray 代理核心与深度分流矩阵${NC}"
    if systemctl is-active xray >/dev/null 2>&1; then
        local svc_user cur_xv
        svc_user=$(systemctl show -p User --value xray 2>/dev/null || echo "root")
        [[ -z "$svc_user" ]] && svc_user="root"
        cur_xv=$(get_installed_xray_ver)
        echo -e "  Xray 服务状态     : ${BOLD}${GREEN}运行中 (Active)${NC} (版本: ${cur_xv} / 运行账户: ${svc_user})"
        if is_xray_pqc_enforced; then
            echo -e "  握手加密轨道      : ${BOLD}${YELLOW}🚀 后量子强制轨道 (X25519MLKEM768 | 首包 ~1.8KB 双分片 | 适合直连)${NC}"
        else
            echo -e "  握手加密轨道      : ${BOLD}${GREEN}🛡️ 中转稳连经典轨道 (X25519 | 首包 ~500B 单包 | 跨中转防断流)${NC}"
        fi
        if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
            local curr_port curr_sni curr_uuid min_ver acc_log saved_dir saved_rly saved_alias warp_ep
            curr_port=$(jq -r '.inbounds[0].port // 443' /usr/local/etc/xray/config.json 2>/dev/null)
            curr_sni=$(jq -r '.inbounds[0].streamSettings.realitySettings.serverNames[0] // "未知"' /usr/local/etc/xray/config.json 2>/dev/null)
            curr_uuid=$(jq -r '.inbounds[0].settings.clients[0].id // "未知"' /usr/local/etc/xray/config.json 2>/dev/null)
            min_ver=$(jq -r '.inbounds[0].streamSettings.realitySettings.minClientVer // "未显式指定"' /usr/local/etc/xray/config.json 2>/dev/null)
            acc_log=$(jq -r '.log.access // "none"' /usr/local/etc/xray/config.json 2>/dev/null)
            saved_dir=$(state_get "domain_dir" "")
            saved_rly=$(state_get "domain_rly" "")
            saved_alias=$(state_get "node_alias" "")
            echo -e "  VLESS 监听端口    : ${BOLD}${curr_port}/tcp${NC}"
            echo -e "  Reality 伪装源站  : ${BOLD}${CYAN}${curr_sni}${NC} (minClientVer: ${min_ver})"
            echo -e "  当前客户端 UUID   : ${curr_uuid}"
            if [[ -n "$saved_dir" || -n "$saved_rly" ]]; then
                echo -e "  已持久化绑定域名  : 直连=${CYAN}${saved_dir:-未绑定}${NC} / 中继=${CYAN}${saved_rly:-同直连}${NC}"
            else
                echo -e "  已持久化绑定域名  : ${YELLOW}未绑定 (可运行 nw domain 补录)${NC}"
            fi
            [[ -n "$saved_alias" ]] && echo -e "  节点自定义别名    : ${BOLD}${saved_alias}${NC}"
            if [[ "$acc_log" == "none" || -z "$acc_log" ]]; then
                echo -e "  Access 访问日志   : ${BOLD}${GREEN}隐私无日志模式 (none)${NC}"
            else
                echo -e "  Access 访问日志   : ${acc_log}"
            fi

            local v6_tag
            v6_tag=$(jq -r '.routing.rules[] | select((.ip // []) | index("::/0")) | .outboundTag' /usr/local/etc/xray/config.json 2>/dev/null | head -n1 || echo "")
            if [[ "$v6_tag" == "block" ]]; then
                echo -e "  代理 IPv6 出站策略: ${BOLD}${GREEN}出站阻断 (Block ::/0，纯净 IPv4 模式)${NC}"
            elif [[ "$v6_tag" == "warp" ]]; then
                echo -e "  代理 IPv6 出站策略: ${BOLD}${CYAN}WARP IPv6 兜底 (隐藏原生 IPv6，展示 Cloudflare IPv6)${NC}"
            else
                echo -e "  代理 IPv6 出站策略: ${YELLOW}原生直连 (若访问 IPv6 目标将直接暴露 VPS IPv6)${NC}"
            fi

            local dns_qs
            dns_qs=$(jq -r '.dns.queryStrategy // "默认"' /usr/local/etc/xray/config.json 2>/dev/null)
            if [[ "$dns_qs" == "UseIPv4" ]]; then
                echo -e "  Xray DNS 查询策略 : ${BOLD}${GREEN}UseIPv4 (强制仅解析 A 记录，彻底杜绝 AAAA 泄露)${NC}"
            else
                echo -e "  Xray DNS 查询策略 : ${dns_qs}"
            fi

            if grep -q '"domain:geolocation.googleapis.com"' /usr/local/etc/xray/config.json 2>/dev/null; then
                echo -e "  Geolocation 黑洞  : ${BOLD}${GREEN}已生效 (Wi-Fi/基站防物理位置泄露)${NC}"
            else
                echo -e "  Geolocation 黑洞  : ${YELLOW}未配置${NC}"
            fi
            warp_ep=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.peers[0].endpoint // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
            if [[ -n "$warp_ep" ]]; then
                echo -e "  WARP 兜底出站     : ${BOLD}${GREEN}已集成${NC} (Endpoint: ${warp_ep})"
            else
                echo -e "  WARP 兜底出站     : ${YELLOW}未启用${NC}"
            fi

            # ACME 真证书与 Hysteria2 扩展协议状态
            if has_valid_tls_cert; then
                local c_dom c_days c_mode
                c_dom=$(get_cert_primary_domain)
                c_days=$(get_cert_days_left)
                c_mode=$(state_get "cert_mode" "acme")
                echo -e "  ACME TLS 真证书   : ${BOLD}${GREEN}有效${NC} (${CYAN}${c_dom}${NC} | 剩余 ${BOLD}${c_days:-?} 天${NC} | 模式: ${c_mode})"
            elif [[ "$(state_get hy2_enabled false)" == "true" ]]; then
                echo -e "  ACME TLS 真证书   : ${BOLD}${RED}缺失或已过期 (请运行 nw cert 签发)${NC}"
            else
                echo -e "  ACME TLS 真证书   : 未签发 (纯 VLESS-Reality 无需证书)"
            fi

            local hy2_cfg_port
            hy2_cfg_port=$(jq -r '.inbounds[] | select(.tag=="hysteria2-in") | .port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
            if [[ -n "$hy2_cfg_port" ]]; then
                local hy2_sni hy2_obfs hy2_hop hy2_sock_badge=""
                hy2_sni=$(state_get "hy2_sni" "$(get_cert_primary_domain)")
                hy2_obfs=$(state_get "hy2_obfs_pass" "")
                hy2_hop=$(state_get "hy2_hop_range" "")
                if ss -ulnp 2>/dev/null | grep -qE ":${hy2_cfg_port}[[:space:]].*xray"; then
                    hy2_sock_badge="监听活跃 ✅"
                else
                    hy2_sock_badge="${YELLOW}未检测到 UDP 监听${NC}"
                fi
                echo -e "  Hysteria2 扩展入站: ${BOLD}${GREEN}已启用${NC} (${BOLD}${hy2_cfg_port}/udp${NC} | SNI: ${CYAN}${hy2_sni:-未知}${NC}${hy2_obfs:+ | Salamander 混淆}${hy2_hop:+ | 跳跃: ${hy2_hop}} | ${hy2_sock_badge})"
            else
                echo -e "  Hysteria2 扩展入站: 未启用 (可运行 ${GREEN}nw hy2${NC} 一键开启)"
            fi

            local xhttp_cfg_port
            xhttp_cfg_port=$(jq -r '.inbounds[] | select(.tag=="vless-xhttp-in") | .port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
            if [[ -n "$xhttp_cfg_port" ]]; then
                local xh_mode xh_host xh_path xh_sock_badge="" xh_mode_desc=""
                xh_mode=$(state_get "xhttp_mode" "cdn")
                xh_host=$(state_get "xhttp_host" "")
                xh_path=$(state_get "xhttp_path" "/xhttp")
                if ss -tlnp 2>/dev/null | grep -qE ":${xhttp_cfg_port}[[:space:]].*xray"; then
                    xh_sock_badge="监听活跃 ✅"
                else
                    xh_sock_badge="${YELLOW}未检测到 TCP 监听${NC}"
                fi
                if [[ "$xh_mode" == "reality" ]]; then
                    xh_mode_desc="Reality 直连"
                else
                    xh_mode_desc="Cloudflare CDN 急救 | Host: ${CYAN}${xh_host:-未设置}${NC}"
                fi
                echo -e "  VLESS-XHTTP 入站  : ${BOLD}${GREEN}已启用${NC} (${BOLD}${xhttp_cfg_port}/tcp${NC} | ${xh_mode_desc} | Path: ${xh_path} | ${xh_sock_badge})"
            else
                echo -e "  VLESS-XHTTP 入站  : 未启用 (可运行 ${GREEN}nw xhttp${NC} 一键开启 CDN 保底通道)"
            fi
        fi
    else
        echo -e "  Xray 服务状态     : ${YELLOW}未安装或未运行${NC}"
    fi

    # 6. 巡检哨兵与工具
    echo -e "\n${BOLD}${BLUE}6. 运维巡检与扩展工具${NC}"
    if systemctl is-active ip-sentinel-agent-daemon >/dev/null 2>&1; then
        echo -e "  IP-Sentinel 哨兵  : ${BOLD}${GREEN}运行中 (守护中)${NC}"
    else
        echo -e "  IP-Sentinel 哨兵  : 未安装 / 未运行"
    fi
    if command -v tcpfit >/dev/null 2>&1; then
        echo -e "  tcpfit 调优工具   : ${BOLD}${GREEN}已就绪${NC} (/usr/local/bin/tcpfit)"
    else
        echo -e "  tcpfit 调优工具   : 未安装"
    fi

    echo ""
    echo "=========================================================================="
    if [[ "${1:-}" != "cli" ]]; then
        read -rp "巡检完成。按回车键返回主菜单..." _
    fi
}

render_client_configs() {
    local port="$1"
    local uuid="$2"
    local sni="$3"
    local target="$4"
    local pub_key="$5"
    local short_id="$6"
    local domain_dir="$7"
    local domain_rly="$8"
    local header_title="$9"
    local show_ssh_meta="${10:-false}"
    local show_qr="${11:-false}"

    local node_alias dialer_proxy
    node_alias=$(state_get "node_alias" "${NODE_FLAG} ${NODE_CITY} 落地")
    dialer_proxy=$(state_get "dialer_proxy_name" "机场-低延迟节点名称")

    local encoded_dir_tag encoded_rly_tag
    encoded_dir_tag=$(url_encode "${node_alias} [直连]")
    encoded_rly_tag=$(url_encode "${node_alias} [中继落地]")

    local cur_xv pqc_yaml_line="" pqc_uri_param="" track_desc=""
    cur_xv=$(get_installed_xray_ver)
    if is_xray_pqc_enforced; then
        pqc_yaml_line=$'\n      support-x25519mlkem768: true'
        pqc_uri_param="&support-x25519mlkem768=true"
        track_desc="${YELLOW}🚀 后量子强制轨道 (v${cur_xv} | 强制 X25519MLKEM768)${NC}"
    else
        pqc_yaml_line=""
        pqc_uri_param=""
        track_desc="${GREEN}🛡️ 中转稳连经典轨道 (v${cur_xv} | 单包 X25519 握手)${NC}"
    fi

    local dir_uri="vless://${uuid}@${domain_dir}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=chrome&pbk=${pub_key}&sid=${short_id}${pqc_uri_param}&type=tcp&headerType=none#${encoded_dir_tag}"
    local rly_uri="vless://${uuid}@${domain_rly}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=chrome&pbk=${pub_key}&sid=${short_id}${pqc_uri_param}&type=tcp&headerType=none#${encoded_rly_tag}"

    # 读取可选 Hysteria2 入站配置
    local hy2_en hy2_port hy2_sni hy2_pass hy2_obfs hy2_up hy2_down hy2_hop hy2_uri=""
    hy2_en=$(state_get "hy2_enabled" "false")
    hy2_pass=$(state_get "hy2_pass" "")
    if [[ "$hy2_en" == "true" && -n "$hy2_pass" ]]; then
        hy2_port=$(state_get "hy2_port" "443")
        hy2_sni=$(state_get "hy2_sni" "$domain_dir")
        hy2_obfs=$(state_get "hy2_obfs_pass" "")
        hy2_up=$(state_get "hy2_up_mbps" "0")
        hy2_down=$(state_get "hy2_down_mbps" "0")
        hy2_hop=$(state_get "hy2_hop_range" "")

        local hy2_pass_enc hy2_tag_enc hy2_qs
        hy2_pass_enc=$(url_encode "$hy2_pass")
        hy2_tag_enc=$(url_encode "${node_alias} [Hysteria2]")
        hy2_qs="sni=${hy2_sni}"
        if [[ -n "$hy2_hop" ]]; then
            hy2_qs="${hy2_qs}&mport=${hy2_hop}"
        fi
        if [[ -n "$hy2_obfs" ]]; then
            local hy2_obfs_enc
            hy2_obfs_enc=$(url_encode "$hy2_obfs")
            hy2_qs="${hy2_qs}&obfs=salamander&obfs-password=${hy2_obfs_enc}"
        fi
        hy2_uri="hysteria2://${hy2_pass_enc}@${hy2_sni}:${hy2_port}/?${hy2_qs}#${hy2_tag_enc}"
    else
        hy2_en="false"
    fi

    # 读取可选 VLESS-XHTTP 入站配置 (v2.7.5)
    local xhttp_en xhttp_mode xhttp_port xhttp_host xhttp_path xhttp_uri=""
    xhttp_en=$(state_get "xhttp_enabled" "false")
    xhttp_mode=$(state_get "xhttp_mode" "cdn")
    xhttp_port=$(state_get "xhttp_port" "8443")
    xhttp_host=$(state_get "xhttp_host" "")
    xhttp_path=$(state_get "xhttp_path" "/xhttp")
    [[ "$xhttp_path" != /* ]] && xhttp_path="/${xhttp_path}"
    if [[ "$xhttp_en" == "true" ]]; then
        local xh_path_enc xh_tag_enc
        xh_path_enc=$(url_encode "$xhttp_path")
        if [[ "$xhttp_mode" == "reality" ]]; then
            xh_tag_enc=$(url_encode "${node_alias} [XHTTP-Reality]")
            xhttp_uri="vless://${uuid}@${domain_dir}:${xhttp_port}?encryption=none&security=reality&sni=${sni}&fp=chrome&pbk=${pub_key}&sid=${short_id}${pqc_uri_param}&type=xhttp&path=${xh_path_enc}&mode=stream-one#${xh_tag_enc}"
        elif [[ -n "$xhttp_host" ]]; then
            xh_tag_enc=$(url_encode "${node_alias} [XHTTP-CDN]")
            xhttp_uri="vless://${uuid}@${xhttp_host}:${xhttp_port}?encryption=none&security=tls&sni=${xhttp_host}&fp=chrome&alpn=h2%2Chttp%2F1.1&type=xhttp&host=${xhttp_host}&path=${xh_path_enc}&mode=packet-up#${xh_tag_enc}"
        else
            xhttp_en="false"
        fi
    fi

    echo ""
    echo "=========================================================================="
    echo -e "         ${BOLD}${GREEN}${header_title}${NC}"
    echo "=========================================================================="
    echo -e "  节点地理标识      : ${BOLD}${NODE_FLAG} ${NODE_COUNTRY} - ${NODE_CITY}${NC} (${NODE_ISP})"
    echo -e "  节点展示名称      : ${BOLD}${node_alias}${NC}"
    echo -e "  公网 IP 地址      : ${BOLD}${CYAN}${SERVER_IP}${NC}"
    if [[ "$show_ssh_meta" == "true" ]]; then
        echo -e "  SSH 登录端口      : ${BOLD}${YELLOW}${TARGET_SSH_PORT}${NC} (运维用户: ${MAINT_USER} / 仅密钥登录)"
    fi
    echo -e "  Xray 核心与轨道   : ${BOLD}${track_desc}"
    echo -e "  VLESS 监听端口    : ${BOLD}${port} (TCP)${NC}"
    echo -e "  连接地址 (直连)   : ${BOLD}${CYAN}${domain_dir}${NC}"
    if [[ "$domain_rly" != "$domain_dir" ]]; then
        echo -e "  连接地址 (中继)   : ${BOLD}${CYAN}${domain_rly}${NC}"
    fi
    echo -e "  Reality 伪装源站  : ${BOLD}${target}${NC} (SNI: ${sni})"
    echo -e "  Reality PublicKey : ${BOLD}${GREEN}${pub_key}${NC}"
    echo -e "  Reality ShortId   : ${BOLD}${short_id}${NC}"
    echo -e "  VLESS UUID        : ${BOLD}${uuid}${NC}"
    echo -e "  Client Fingerprint: ${BOLD}chrome${NC}"
    if [[ "$hy2_en" == "true" ]]; then
        echo -e "  Hysteria2 扩展入站: ${BOLD}${GREEN}${hy2_port}/udp${NC} (SNI: ${CYAN}${hy2_sni}${NC}${hy2_hop:+ | 端口跳跃: ${hy2_hop}}${hy2_obfs:+ | Salamander 混淆} | 真 CA 严格校验证书)"
    fi
    if [[ "$xhttp_en" == "true" ]]; then
        if [[ "$xhttp_mode" == "reality" ]]; then
            echo -e "  VLESS-XHTTP 入站  : ${BOLD}${GREEN}${xhttp_port}/tcp${NC} (Reality 直连备用 | Path: ${xhttp_path})"
        else
            echo -e "  VLESS-XHTTP 入站  : ${BOLD}${GREEN}${xhttp_port}/tcp${NC} (Cloudflare CDN 急救 | Host: ${CYAN}${xhttp_host}${NC} | Path: ${xhttp_path} | Full strict)"
        fi
    fi
    if [[ "$show_ssh_meta" == "true" ]]; then
        echo -e "  全局快捷启动命令  : ${BOLD}${GREEN}nw${NC} / ${BOLD}${GREEN}nodewiz${NC} (status / link / cert / hy2 / xhttp / domain / test / log / ban / patch / upgrade / update)"
        echo -e "  核心安全防线      : ${BOLD}UFW 白名单 / Fail2ban / Geolocation黑洞 / WARP兜底 / BBR / MPTCP封堵${NC}"
    fi
    echo "=========================================================================="

    if is_xray_pqc_enforced; then
        echo -e "\n${BOLD}${YELLOW}⚠️ 【跨境中转分片断流预警 (X25519MLKEM768)】${NC}"
        echo -e "  1. 当前服务端 (v${cur_xv}) 强制要求后量子握手，下方配置已自动附带 ${CYAN}support-x25519mlkem768: true${NC}。"
        echo -e "  2. 后量子密钥会使客户端发出的 TLS ClientHello 膨胀至 ~1.8KB (拆分为 2 个 TCP 分片)。"
        echo -e "     ${YELLOW}若配合跨境四层中转 (如 nftables 转发) 出现偶发 connection closed，请运行 ${BOLD}${GREEN}nw${NC}${YELLOW} -> ${BOLD}[7]${NC}${YELLOW} -> ${BOLD}[1]${NC}${YELLOW} 一键切换至 ${XRAY_CLASSIC_VER} 经典单包版！${NC}"
    else
        echo -e "\n${BOLD}${GREEN}🛡️ 【中转稳连经典模式提示 (单包 X25519 握手)】${NC}"
        echo -e "  1. 当前服务端运行于 ${BOLD}${GREEN}v${cur_xv}${NC} 经典轨道，下方配置与链接已${BOLD}自动剔除${NC}后量子参数。"
        echo -e "  2. ${BOLD}${YELLOW}重要：若您在 Sub-Store 或客户端中托管此节点，请务必关闭/移除该节点的 support-x25519mlkem768: true！${NC}"
        echo -e "     只有客户端关闭该项，发往中转机的 ClientHello 才会回落至 ~500B 单包，彻底杜绝跨境分片并发流控丢包 (connection closed)。"
    fi

    echo -e "\n${BOLD}${BLUE}【1. Clash Meta (Mihomo) / Clash Verge 客户端配置块】${NC}"
    echo -e "${YELLOW}直接复制以下内容粘贴至你的 Clash 配置文件 proxies: 列表下：${NC}\n"

    cat <<EOF
proxies:
  # ================= 模式 1: 直连模式 =================
  - name: "${node_alias} [直连]"
    type: vless
    server: ${domain_dir}
    port: ${port}
    uuid: ${uuid}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${sni}
    reality-opts:
      public-key: ${pub_key}
      short-id: ${short_id}${pqc_yaml_line}
    client-fingerprint: chrome

  # ================= 模式 2: 链式中继落地模式 =================
  - name: "${node_alias} [中继落地]"
    type: vless
    server: ${domain_rly}
    port: ${port}
    uuid: ${uuid}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${sni}
    reality-opts:
      public-key: ${pub_key}
      short-id: ${short_id}${pqc_yaml_line}
    client-fingerprint: chrome
    dialer-proxy: "${dialer_proxy}"
EOF

    if [[ "$hy2_en" == "true" ]]; then
        cat <<EOF

  # ================= 模式 3: Hysteria2 (UDP/QUIC 高速直连) =================
  - name: "${node_alias} [Hysteria2]"
    type: hysteria2
    server: ${hy2_sni}
    port: ${hy2_port}
EOF
        if [[ -n "$hy2_hop" ]]; then
            cat <<EOF
    ports: ${hy2_hop}
    hop-interval: 30
EOF
        fi
        cat <<EOF
    password: ${hy2_pass}
    sni: ${hy2_sni}
    alpn:
      - h3
EOF
        if [[ -n "$hy2_obfs" ]]; then
            cat <<EOF
    obfs: salamander
    obfs-password: ${hy2_obfs}
EOF
        fi
        if [[ "$hy2_up" =~ ^[0-9]+$ ]] && (( hy2_up > 0 )); then
            echo "    up: \"${hy2_up} Mbps\""
        fi
        if [[ "$hy2_down" =~ ^[0-9]+$ ]] && (( hy2_down > 0 )); then
            echo "    down: \"${hy2_down} Mbps\""
        fi
        echo "    skip-cert-verify: false"
    fi

    if [[ "$xhttp_en" == "true" ]]; then
        if [[ "$xhttp_mode" == "reality" ]]; then
            cat <<EOF

  # ================= 模式 4: VLESS + XHTTP (Reality 直连备用) =================
  - name: "${node_alias} [XHTTP-Reality]"
    type: vless
    server: ${domain_dir}
    port: ${xhttp_port}
    uuid: ${uuid}
    network: xhttp
    tls: true
    udp: true
    servername: ${sni}
    reality-opts:
      public-key: ${pub_key}
      short-id: ${short_id}${pqc_yaml_line}
    client-fingerprint: chrome
    xhttp-opts:
      path: "${xhttp_path}"
      mode: stream-one
EOF
        else
            cat <<EOF

  # ================= 模式 4: VLESS + XHTTP (Cloudflare CDN 急救保底) =================
  - name: "${node_alias} [XHTTP-CDN]"
    type: vless
    server: ${xhttp_host}
    port: ${xhttp_port}
    uuid: ${uuid}
    network: xhttp
    tls: true
    udp: true
    alpn:
      - h2
      - http/1.1
    servername: ${xhttp_host}
    skip-cert-verify: false
    client-fingerprint: chrome
    xhttp-opts:
      path: "${xhttp_path}"
      host: "${xhttp_host}"
      mode: packet-up
EOF
        fi
    fi

    echo -e "\n${BOLD}${BLUE}【2. Sub-Store / Shadowrocket / 通用一键导入链接】${NC}"
    echo -e "* 直连模式 (VLESS-Reality)："
    echo -e "${CYAN}${dir_uri}${NC}"
    echo -e "* 链式中继落地模式 (VLESS-Reality)："
    echo -e "${CYAN}${rly_uri}${NC}"
    if [[ "$hy2_en" == "true" && -n "$hy2_uri" ]]; then
        echo -e "* Hysteria2 高速直连模式 (UDP/QUIC)："
        echo -e "${CYAN}${hy2_uri}${NC}"
    fi
    if [[ "$xhttp_en" == "true" && -n "$xhttp_uri" ]]; then
        if [[ "$xhttp_mode" == "reality" ]]; then
            echo -e "* VLESS-XHTTP 备用直连模式 (Reality)："
        else
            echo -e "* VLESS-XHTTP 急救保底模式 (Cloudflare CDN)："
        fi
        echo -e "${CYAN}${xhttp_uri}${NC}"
    fi

    if [[ "$show_qr" == "true" ]]; then
        if command -v qrencode >/dev/null 2>&1; then
            echo -e "\n${BOLD}${BLUE}【3. 手机客户端扫码导入二维码 (VLESS 直连模式)】${NC}"
            qrencode -t ANSIUTF8 -m 2 "$dir_uri" 2>/dev/null || true
            if [[ "$hy2_en" == "true" && -n "$hy2_uri" ]]; then
                echo -e "\n${BOLD}${BLUE}【4. 手机客户端扫码导入二维码 (Hysteria2 高速模式)】${NC}"
                qrencode -t ANSIUTF8 -m 2 "$hy2_uri" 2>/dev/null || true
            fi
            if [[ "$xhttp_en" == "true" && -n "$xhttp_uri" ]]; then
                echo -e "\n${BOLD}${BLUE}【5. 手机客户端扫码导入二维码 (VLESS-XHTTP 模式)】${NC}"
                qrencode -t ANSIUTF8 -m 2 "$xhttp_uri" 2>/dev/null || true
            fi
        else
            msg_warn "未安装 qrencode，无法生成终端二维码 (可执行 apt install -y qrencode)。"
        fi
    fi
}

view_client_configs() {
    local call_mode="${1:-menu}"
    local qr_flag="${2:-false}"
    print_banner
    if ! systemctl is-active xray >/dev/null 2>&1 || [[ ! -f /usr/local/etc/xray/config.json ]]; then
        msg_err "当前节点尚未安装或运行 Xray 核心，无法生成客户端链接。请先选择 [1] 或 [4] 进行部署。"
        if [[ "$call_mode" != "cli" ]]; then
            read -rp "按回车键返回主菜单..." _
        fi
        return
    fi

    msg_info "正在读取现有 Xray 凭据与持久化域名并生成最新客户端配置..."

    local cfg="/usr/local/etc/xray/config.json"
    local uuid sni target port priv_key pub_key short_id domain_dir domain_rly

    uuid=$(jq -r '.inbounds[0].settings.clients[0].id // empty' "$cfg" 2>/dev/null)
    port=$(jq -r '.inbounds[0].port // 443' "$cfg" 2>/dev/null)
    sni=$(jq -r '.inbounds[0].streamSettings.realitySettings.serverNames[0] // empty' "$cfg" 2>/dev/null)
    target=$(jq -r '.inbounds[0].streamSettings.realitySettings.target // empty' "$cfg" 2>/dev/null)
    priv_key=$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey // empty' "$cfg" 2>/dev/null)
    short_id=$(jq -r '.inbounds[0].streamSettings.realitySettings.shortIds[0] // empty' "$cfg" 2>/dev/null)
    domain_dir=$(state_get "domain_dir" "$SERVER_IP")
    domain_rly=$(state_get "domain_rly" "$domain_dir")

    if [[ -n "$priv_key" ]]; then
        pub_key=$(xray x25519 -i "$priv_key" 2>/dev/null | grep -iE 'Password|Public' | awk '{print $NF}' || echo "")
    fi

    render_client_configs "$port" "$uuid" "$sni" "$target" "$pub_key" "$short_id" "$domain_dir" "$domain_rly" \
        "📋 NodeWizard 当前节点客户端订阅配置与一键链接" "false" "$qr_flag"

    echo ""
    echo "=========================================================================="
    if [[ "$call_mode" != "cli" ]]; then
        if command -v qrencode >/dev/null 2>&1 && [[ "$qr_flag" != "true" ]]; then
            read -rp "提取完成。输入 q 显示终端二维码，或直接回车返回主菜单: " qr_opt
            if [[ "$qr_opt" =~ ^[Qq]$ ]]; then
                local node_alias encoded_dir_tag pqc_p=""
                node_alias=$(state_get "node_alias" "${NODE_FLAG} ${NODE_CITY} 落地")
                encoded_dir_tag=$(url_encode "${node_alias} [直连]")
                is_xray_pqc_enforced && pqc_p="&support-x25519mlkem768=true"
                local qr_uri="vless://${uuid}@${domain_dir}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=chrome&pbk=${pub_key}&sid=${short_id}${pqc_p}&type=tcp&headerType=none#${encoded_dir_tag}"
                echo -e "\n${BOLD}${BLUE}【手机客户端扫码导入二维码 (VLESS 直连模式)】${NC}"
                qrencode -t ANSIUTF8 -m 2 "$qr_uri" 2>/dev/null || true

                local hy2_en hy2_pass
                hy2_en=$(state_get "hy2_enabled" "false")
                hy2_pass=$(state_get "hy2_pass" "")
                if [[ "$hy2_en" == "true" && -n "$hy2_pass" ]]; then
                    local hy2_port hy2_sni hy2_obfs hy2_hop hy2_qs hy2_pass_enc hy2_tag_enc hy2_qr_uri
                    hy2_port=$(state_get "hy2_port" "443")
                    hy2_sni=$(state_get "hy2_sni" "$domain_dir")
                    hy2_obfs=$(state_get "hy2_obfs_pass" "")
                    hy2_hop=$(state_get "hy2_hop_range" "")
                    hy2_pass_enc=$(url_encode "$hy2_pass")
                    hy2_tag_enc=$(url_encode "${node_alias} [Hysteria2]")
                    hy2_qs="sni=${hy2_sni}"
                    [[ -n "$hy2_hop" ]] && hy2_qs="${hy2_qs}&mport=${hy2_hop}"
                    if [[ -n "$hy2_obfs" ]]; then
                        hy2_qs="${hy2_qs}&obfs=salamander&obfs-password=$(url_encode "$hy2_obfs")"
                    fi
                    hy2_qr_uri="hysteria2://${hy2_pass_enc}@${hy2_sni}:${hy2_port}/?${hy2_qs}#${hy2_tag_enc}"
                    echo -e "\n${BOLD}${BLUE}【手机客户端扫码导入二维码 (Hysteria2 高速模式)】${NC}"
                    qrencode -t ANSIUTF8 -m 2 "$hy2_qr_uri" 2>/dev/null || true
                fi

                local xh_en xh_mode xh_port xh_host xh_path xh_path_enc xh_qr_uri=""
                xh_en=$(state_get "xhttp_enabled" "false")
                if [[ "$xh_en" == "true" ]]; then
                    xh_mode=$(state_get "xhttp_mode" "cdn")
                    xh_port=$(state_get "xhttp_port" "8443")
                    xh_host=$(state_get "xhttp_host" "")
                    xh_path=$(state_get "xhttp_path" "/xhttp")
                    [[ "$xh_path" != /* ]] && xh_path="/${xh_path}"
                    xh_path_enc=$(url_encode "$xh_path")
                    if [[ "$xh_mode" == "reality" ]]; then
                        xh_qr_uri="vless://${uuid}@${domain_dir}:${xh_port}?encryption=none&security=reality&sni=${sni}&fp=chrome&pbk=${pub_key}&sid=${short_id}${pqc_p}&type=xhttp&path=${xh_path_enc}&mode=stream-one#$(url_encode "${node_alias} [XHTTP-Reality]")"
                    elif [[ -n "$xh_host" ]]; then
                        xh_qr_uri="vless://${uuid}@${xh_host}:${xh_port}?encryption=none&security=tls&sni=${xh_host}&fp=chrome&alpn=h2%2Chttp%2F1.1&type=xhttp&host=${xh_host}&path=${xh_path_enc}&mode=packet-up#$(url_encode "${node_alias} [XHTTP-CDN]")"
                    fi
                    if [[ -n "$xh_qr_uri" ]]; then
                        echo -e "\n${BOLD}${BLUE}【手机客户端扫码导入二维码 (VLESS-XHTTP 模式)】${NC}"
                        qrencode -t ANSIUTF8 -m 2 "$xh_qr_uri" 2>/dev/null || true
                    fi
                fi
                read -rp "按回车键返回主菜单..." _
            fi
        else
            read -rp "提取完成。按回车键返回主菜单..." _
        fi
    fi
}

# 节点域名、展示别名与 Clash 中继节点名持久化配置 (nw domain，方便老机器一键补录)
manage_node_profile() {
    local call_mode="${1:-menu}"
    print_banner
    echo -e "${BOLD}${CYAN}🏷️【节点域名与客户端展示信息管理 (持久化至 state.json)】${NC}\n"

    local cur_dir cur_rly cur_alias cur_dialer
    cur_dir=$(state_get "domain_dir" "$SERVER_IP")
    cur_rly=$(state_get "domain_rly" "$cur_dir")
    cur_alias=$(state_get "node_alias" "${NODE_FLAG} ${NODE_CITY} 落地")
    cur_dialer=$(state_get "dialer_proxy_name" "机场-低延迟节点名称")

    echo -e "当前已保存配置:"
    echo -e "  * 直连域名/IP     : ${BOLD}${CYAN}${cur_dir}${NC}"
    echo -e "  * 中继域名/IP     : ${BOLD}${CYAN}${cur_rly}${NC}"
    echo -e "  * 节点展示别名    : ${BOLD}${GREEN}${cur_alias}${NC}"
    echo -e "  * Clash 中继代理名: ${BOLD}${YELLOW}${cur_dialer}${NC}\n"

    read -rp "请输入【直连域名或 IP】 (直接回车保持 ${cur_dir}): " in_dir
    local new_dir="${in_dir:-$cur_dir}"
    new_dir=$(printf '%s' "$new_dir" | tr -d '[:space:]')

    local def_rly="$cur_rly"
    [[ -n "$in_dir" ]] && def_rly="$new_dir"
    read -rp "请输入【中继域名或 IP】 (直接回车保持 ${def_rly}): " in_rly
    local new_rly="${in_rly:-$def_rly}"
    new_rly=$(printf '%s' "$new_rly" | tr -d '[:space:]')

    read -rp "请输入【节点展示别名】 (直接回车保持 ${cur_alias}): " in_alias
    local new_alias="${in_alias:-$cur_alias}"

    read -rp "请输入【Clash dialer-proxy 预设中继名】 (直接回车保持 ${cur_dialer}): " in_dialer
    local new_dialer="${in_dialer:-$cur_dialer}"

    state_set "domain_dir" "$new_dir"
    state_set "domain_rly" "$new_rly"
    state_set "node_alias" "$new_alias"
    state_set "dialer_proxy_name" "$new_dialer"

    echo ""
    msg_ok "节点域名与展示信息已持久化保存！后续执行 ${BOLD}nw link${NC} 将自动套用最新配置。"
    if [[ "$call_mode" != "cli" ]]; then
        read -rp "按回车键返回..." _
    fi
}
