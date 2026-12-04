# ── 6. 社区扩展、交付物、双轨热升级维护、体检与 Fail2ban 封禁管理 ────────────
optional_community_extensions() {
    msg_step "【扩展组件】社区专业工具按需交互 (IP-Sentinel & tcpfit)"

    echo ""
    read -rp "是否在此节点部署 IP-Sentinel 巡检与防风控哨兵？[y/N] (默认 N): " deploy_sentinel
    deploy_sentinel=${deploy_sentinel:-N}

    if [[ "$deploy_sentinel" =~ ^[Yy]$ ]]; then
        msg_info "正在直接拉起 IP-Sentinel 官方交互安装向导..."
        echo -e "${YELLOW}>> 提示: 官方脚本将自动检测端口、配置告警与防火墙，请按其原生提示输入即可。${NC}"
        bash -c "$(curl -fsSL https://raw.githubusercontent.com/hotyue/IP-Sentinel/main/install.sh)" || true
        msg_ok "IP-Sentinel 安装流程执行完毕"
    else
        msg_info "已跳过 IP-Sentinel 部署。"
    fi

    echo ""
    read -rp "是否立即启动 tcpfit 进行深度网络画像与限速拐点探测？[y/N] (默认 N，可随时在终端输入 tcpfit 单独执行): " run_tcpfit
    run_tcpfit=${run_tcpfit:-N}

    if [[ "$run_tcpfit" =~ ^[Yy]$ ]]; then
        msg_info "启动 tcpfit 社区调优引擎..."
        if command -v tcpfit >/dev/null 2>&1; then
            /usr/local/bin/tcpfit
        else
            bash <(curl -fsSL https://raw.githubusercontent.com/Kylin010/tcpfit/main/tcpfit.sh)
        fi
    else
        msg_info "已跳过现场 tcpfit 测速。${BOLD}系统已具有原生 BBR+FQ 保底，后续有空可随时在终端输入 tcpfit 运行。${NC}"
    fi
}

generate_client_configs() {
    msg_step "【交付物】生成客户端开箱即用型订阅配置"

    if [[ -z "${TARGET_SSH_PORT:-}" ]]; then
        TARGET_SSH_PORT=$(get_current_ssh_port)
    fi
    if [[ -z "${MAINT_USER:-}" ]]; then
        local existing_s=($(detect_existing_sudoers))
        if [[ ${#existing_s[@]} -gt 0 ]]; then
            MAINT_USER="${existing_s[0]}"
        else
            MAINT_USER="root"
        fi
    fi

    local prev_dir prev_rly
    prev_dir=$(state_get "domain_dir" "$SERVER_IP")
    prev_rly=$(state_get "domain_rly" "$prev_dir")

    echo ""
    read -rp "请输入为此节点绑定的【直连域名】 (直接回车使用默认: ${prev_dir}): " input_dir_dom
    local domain_dir="${input_dir_dom:-$prev_dir}"
    domain_dir=$(printf '%s' "$domain_dir" | tr -d '[:space:]')

    local default_rly="$prev_rly"
    [[ -n "$input_dir_dom" ]] && default_rly="$domain_dir"
    read -rp "请输入为此节点绑定的【中继域名】 (直接回车使用默认: ${default_rly}): " input_rly_dom
    local domain_rly="${input_rly_dom:-$default_rly}"
    domain_rly=$(printf '%s' "$domain_rly" | tr -d '[:space:]')

    state_set "domain_dir" "$domain_dir"
    state_set "domain_rly" "$domain_rly"

    local show_qr_post="false"
    if command -v qrencode >/dev/null 2>&1; then
        read -rp "是否在交付结果中附带手机扫码二维码？[y/N] (默认 N): " qr_ans
        [[ "$qr_ans" =~ ^[Yy]$ ]] && show_qr_post="true"
    fi

    render_client_configs "${XRAY_PORT:-443}" "$VLESS_UUID" "$REALITY_SNI" "$REALITY_TARGET" \
        "$REALITY_PUB_KEY" "$REALITY_SHORT_ID" "$domain_dir" "$domain_rly" \
        "🎉 恭喜！NodeWizard 已成功完成工业级代理节点交付！" "true" "$show_qr_post"

    echo -e "\n=========================================================================="
    echo -e "                   ${BOLD}${RED}⚠️  新机上线后必做的 3 项外部核验 ⚠️${NC}"
    echo "=========================================================================="
    echo -e " 1. ${BOLD}云服务商网页控制台安全组 (Security Group)${NC}："
    echo -e "    若机器位于 AWS / 阿里云 / 腾讯云 / 甲骨文 / 搬瓦工等，请在网页后台放行："
    echo -e "    - SSH 端口: ${BOLD}${YELLOW}${TARGET_SSH_PORT}/tcp${NC}"
    echo -e "    - Xray 端口: ${BOLD}${GREEN}${XRAY_PORT:-443}/tcp${NC}"
    if [[ "$(state_get hy2_enabled false)" == "true" ]]; then
        local sg_hy2_port sg_hy2_hop
        sg_hy2_port=$(state_get "hy2_port" "443")
        sg_hy2_hop=$(state_get "hy2_hop_range" "")
        echo -e "    - Hysteria2 端口: ${BOLD}${GREEN}${sg_hy2_port}/udp${NC}"
        if [[ -n "$sg_hy2_hop" ]]; then
            echo -e "    - Hysteria2 跳跃端口段: ${BOLD}${GREEN}${sg_hy2_hop}/udp${NC}"
        fi
    fi
    if [[ "$(state_get xhttp_enabled false)" == "true" ]]; then
        local sg_xh_port
        sg_xh_port=$(state_get "xhttp_port" "8443")
        echo -e "    - VLESS-XHTTP 端口: ${BOLD}${GREEN}${sg_xh_port}/tcp${NC}"
    fi
    echo ""
    echo -e " 2. ${BOLD}免密 SSH 登录测试 (千万别关当前窗口！)${NC}："
    echo -e "    请保持当前终端窗口打开，在本地另开新终端执行："
    echo -e "    ${BOLD}ssh -p ${TARGET_SSH_PORT} ${MAINT_USER}@${SERVER_IP}${NC}"
    echo -e "    测试确认能够成功免密登录且可 ${BOLD}sudo -i${NC} 后，方可关闭原窗口。"
    echo ""
    echo -e " 3. ${BOLD}Cloudflare DNS 域名解析 (若配置了子域名)${NC}："
    echo -e "    添加 A 记录指向 ${SERVER_IP}，${RED}${BOLD}务必保持灰云 (DNS only)${NC}，切勿开启小黄云 CDN！"
    echo "=========================================================================="
}

upgrade_xray_core_and_migrate() {
    local call_mode="${1:-menu}"
    local target_track="${2:-}"
    print_banner

    local old_xray_ver="未安装"
    if command -v xray >/dev/null 2>&1; then
        old_xray_ver=$(get_installed_xray_ver)
        [[ -z "$old_xray_ver" ]] && old_xray_ver="未知"
    fi

    if [[ -z "$target_track" ]]; then
        echo -e "${BOLD}${CYAN}🔄【Xray 核心双轨切换与老机无损热升级向导】${NC} (当前已安装版本: ${BOLD}${GREEN}${old_xray_ver}${NC})\n"
        echo -e "请选择目标 Xray-core 内核轨道："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🛡️ 中转稳连经典版 (${XRAY_CLASSIC_VER}) [解决跨中转 connection closed 断流首选]${NC}"
        echo -e "      * 强制后量子前最后一个官方版本，TLS ClientHello 保持 ~500B 单包发送"
        echo -e "      * 彻底规避跨境四层中转 (如 nftables) 因 mlkem768 握手分片引发的并发流控丢包"
        echo -e "  ${BOLD}[2]${NC} ${YELLOW}🚀 最新后量子加密版 (latest) [强制 X25519MLKEM768，适合纯直连节点]${NC}"
        echo -e "      * 跟进官方最新 Release 与代码层安全修复，客户端需开启 support-x25519mlkem768: true"
        echo ""
        read -rp "请选择要切换/升级的目标轨道 [1-2] (默认 1): " up_track_opt
        up_track_opt=${up_track_opt:-1}
        if [[ "$up_track_opt" == "2" ]]; then
            target_track="latest"
        else
            target_track="classic"
        fi
    fi

    XRAY_CORE_TRACK="$target_track"
    msg_step "【核心与基座无损热升级】正在同步依赖、应用老机基座热补丁、切换 Xray 核心 (${target_track}) 并迁移配置..."

    # 1. 更新系统关键基础依赖 + 自动应用老 VPS 零断连系统基座热补丁
    msg_info "1/5 正在同步 apt 基础依赖 (含 python3-systemd)..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y -qq >/dev/null 2>&1 || true
    apt-get install -y -qq curl wget jq unzip openssl ca-certificates logrotate python3 python3-systemd >/dev/null 2>&1 || \
    apt-get install -y -qq curl wget jq unzip openssl ca-certificates logrotate python3 >/dev/null 2>&1 || true
    apt-get install -y -qq qrencode >/dev/null 2>&1 || true
    msg_ok "系统基础依赖同步就绪"

    msg_info "2/5 正在应用老节点零断连基座热补丁 (Fail2ban/自动安全更新/防泛洪/历史备份权限)..."
    apply_base_patches "inline"

    # 3. 按选定轨道安装/切换 Xray-core 与最新 GeoIP/GeoSite 路由规则库
    msg_info "3/5 正在安装/切换 Xray-core 并同步最新 GeoIP/GeoSite 路由数据库 (原版本: ${old_xray_ver})..."
    if ! install_xray_core_by_track "$target_track"; then
        msg_err "Xray-core 安装/切换失败，已保留原有服务配置。"
        if [[ "$call_mode" != "cli" ]]; then
            read -rp "按回车键返回上级菜单..." _
        fi
        return 1
    fi
    local new_xray_ver
    new_xray_ver=$(get_installed_xray_ver)
    [[ -z "$new_xray_ver" ]] && new_xray_ver="未知"
    msg_ok "Xray-core 及 Geo 路由库已就绪: ${BOLD}${YELLOW}${old_xray_ver}${NC} -> ${BOLD}${GREEN}${new_xray_ver}${NC}"

    # 4. 同步更新 tcpfit 工具
    msg_info "4/5 正在同步最新版 tcpfit 网络调优工具..."
    if curl -fsSL --max-time 10 https://raw.githubusercontent.com/Kylin010/tcpfit/main/tcpfit.sh -o /usr/local/bin/tcpfit 2>/dev/null; then
        chmod +x /usr/local/bin/tcpfit 2>/dev/null || true
        msg_ok "tcpfit 调优工具已同步"
    else
        msg_warn "tcpfit 同步超时，跳过此项。"
    fi

    # 5. 无损迁移现有 Xray 配置规范 (保留 UUID/Reality密钥/SNI/WARP/端口/IPv6策略)
    if [[ -f /usr/local/etc/xray/config.json ]]; then
        msg_info "5/5 正在通过纯 jq 无损迁移 Xray 配置规范 (User=xray 最小权限沙箱 / noKernelTun / 安全路由排序)..."
        IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "migrate"
        echo ""
        echo "=========================================================================="
        echo -e "  ${BOLD}${GREEN}🎉 老机基座热补丁、Xray 核心轨道切换与无损配置迁移全部完成！${NC}"
        echo "=========================================================================="
        echo -e "  * Xray 核心版本 : ${BOLD}${old_xray_ver}${NC} -> ${BOLD}${GREEN}${new_xray_ver}${NC}"
        echo -e "  * 凭据保留状态  : ${BOLD}${GREEN}原有 UUID、Reality 密钥、端口、伪装源站、WARP 凭据、IPv6 策略 100% 原样保留${NC}"
        echo -e "  * 权限与安全加固: ${BOLD}${CYAN}User=xray 最小权限沙箱、用户态 WARP、Fail2ban/自动安全更新/防泛洪热补丁${NC}"
        if [[ -z "$(state_get domain_dir "")" ]]; then
            echo -e "  * ${YELLOW}💡 提示: 如本节点已绑定域名，可运行 ${BOLD}${GREEN}nw domain${NC}${YELLOW} 补录一次域名，后续 nw link 自动带出！${NC}"
        fi
        if is_xray_pqc_enforced; then
            echo -e "  * ${BOLD}${YELLOW}⚠️ 客户端配置提醒 (后量子强制轨道):${NC}"
            echo -e "    请确保 Sub-Store 或客户端已为该节点开启 ${CYAN}support-x25519mlkem768: true${NC} (可输入 ${GREEN}nw link${NC} 提取最新链接)。"
        else
            echo -e "  * ${BOLD}${GREEN}🛡️ 客户端防断流关键操作 (中转稳连经典轨道 v${new_xray_ver}):${NC}"
            echo -e "    ${YELLOW}请务必在 Sub-Store 或客户端中【关闭/移除】该节点的 support-x25519mlkem768: true！${NC}"
            echo -e "    (也可直接输入 ${BOLD}${GREEN}nw link${NC} 复制已自动剔除后量子参数的最新纯净链接，使握手包回落至 ~500B 单包)"
        fi
        echo "=========================================================================="
    else
        msg_warn "当前节点尚未部署 /usr/local/etc/xray/config.json，已完成系统基座热补丁与 Xray 二进制预装。"
    fi

    if [[ "$call_mode" != "cli" ]]; then
        read -rp "按回车键返回上级菜单..." _
    fi
}

toggle_xray_access_log() {
    if [[ ! -f /usr/local/etc/xray/config.json ]]; then
        msg_warn "当前节点尚未部署 Xray 配置。"
        sleep 1
        return
    fi
    local cur_acc
    cur_acc=$(jq -r '.log.access // "none"' /usr/local/etc/xray/config.json 2>/dev/null || echo "none")
    if [[ "$cur_acc" == "none" ]]; then
        state_set "access_log" "on"
        msg_info "正在开启 Xray Access 访问日志 (/var/log/xray/access.log)..."
    else
        state_set "access_log" "none"
        msg_info "正在切换至隐私无日志模式 (access: none)..."
    fi
    IPV6_STRATEGY="" REALITY_TARGET="" REALITY_SNI="" setup_xray_and_warp "silent"
    msg_ok "Xray Access 日志策略已更新并热重载生效！"
    sleep 2
}

manage_update_menu() {
    while true; do
        print_banner
        local cur_xver="未安装" track_badge=""
        if command -v xray >/dev/null 2>&1; then
            cur_xver=$(get_installed_xray_ver)
            [[ -z "$cur_xver" ]] && cur_xver="未知"
            if is_xray_pqc_enforced; then
                track_badge="${YELLOW}[🚀 后量子强制轨道 · 强制 mlkem768 | 跨中转易分片断流]${NC}"
            else
                track_badge="${GREEN}[🛡️ 中转稳连经典轨道 · 单包 X25519 | 跨中转防断流 ✅]${NC}"
            fi
        fi
        local remote_ver ver_badge
        remote_ver=$(get_remote_version)
        if [[ "$remote_ver" == "$NW_VERSION" ]]; then
            ver_badge="${GREEN}(云端最新: ${remote_ver} — 已是最新 ✅)${NC}"
        elif [[ "$remote_ver" == "未知" ]]; then
            ver_badge="${YELLOW}(云端版本检测超时)${NC}"
        else
            ver_badge="${YELLOW}${BOLD}(发现云端新版本: ${remote_ver} 🔔 建议更新)${NC}"
        fi
        local acc_badge="未配置"
        if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
            local cur_acc
            cur_acc=$(jq -r '.log.access // "none"' /usr/local/etc/xray/config.json 2>/dev/null)
            if [[ "$cur_acc" == "none" ]]; then
                acc_badge="${GREEN}隐私无日志 (none)${NC}"
            else
                acc_badge="${YELLOW}记录中 (${cur_acc})${NC}"
            fi
        fi
        echo -e "${BOLD}${CYAN}🔄【更新与维护中心 (双轨切换 / 老机热补丁 / 规则库 / 域名与日志)】${NC}\n"
        echo -e "  * 当前脚本版本       : ${BOLD}${GREEN}${NW_VERSION}${NC} (${NW_UPDATED}) ${ver_badge}"
        echo -e "  * 当前 Xray 核心版本 : ${BOLD}${GREEN}${cur_xver}${NC} ${track_badge}"
        echo -e "  * Access 访问日志    : ${acc_badge}"
        echo -e "  * 快捷命令安装路径   : ${BOLD}${INSTALL_PATH}${NC} (别名: ${ALIAS_PATH})\n"
        echo -e "${YELLOW}💡 老 VPS 升级建议: 选 [4] 一条龙自动同步脚本 + 刷系统基座热补丁 + 无损迁移 Xray (不断 SSH、不换密钥)。${NC}\n"
        echo -e "请选择维护操作："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🛡️ 切换/锁定至【中转稳连经典版 ${XRAY_CLASSIC_VER}】+ 基座热补丁 + Geo 规则库与配置迁移${NC}"
        echo -e "  ${BOLD}[2]${NC} ${YELLOW}⚡ 升级至【最新后量子加密版 latest】+ 基座热补丁 + Geo 规则库与配置迁移${NC}"
        echo -e "  ${BOLD}[3]${NC} ${CYAN}📜 仅在线更新 NodeWizard 脚本自身 (GitHub 官方源 + SHA256 校验)${NC}"
        echo -e "  ${BOLD}[4]${NC} ${MAGENTA}🚀 老机全量一条龙升级 (先同步最新脚本，再刷基座热补丁与 Xray 无损迁移)${NC}"
        echo -e "  ${BOLD}[5]${NC} 🔒 切换 Xray Access 访问日志模式 (开启日志 / 隐私无日志 none)"
        echo -e "  ${BOLD}[6]${NC} 🩹 仅执行系统基座热补丁 (不重启 Xray，零 SSH 断连风险)"
        echo -e "  ${BOLD}[7]${NC} 🏷️ 配置/补录绑定域名、节点别名与 Clash 中继节点名 (nw domain)"
        echo -e "  ${BOLD}[0]${NC} 返回上级主菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-7] (默认 1): " up_choice
        up_choice=${up_choice:-1}

        case "$up_choice" in
            1) upgrade_xray_core_and_migrate "menu" "classic" ;;
            2) upgrade_xray_core_and_migrate "menu" "latest" ;;
            3) update_script ;;
            4) update_script "upgrade" ;;
            5) toggle_xray_access_log ;;
            6) apply_base_patches "menu" ;;
            7) manage_node_profile "menu" ;;
            0) return ;;
            *) msg_warn "输入无效，请重新选择。"; sleep 1 ;;
        esac
    done
}

# Fail2ban 封禁列表查看与一键解封 (nw ban [list | unban <IP>])
manage_fail2ban_bans() {
    local subcmd="${1:-menu}"
    local target_ip="${2:-}"

    if ! systemctl is-active --quiet fail2ban 2>/dev/null; then
        msg_warn "Fail2ban 服务未运行，无法查询或管理封禁列表。"
        [[ "$subcmd" == "menu" ]] && read -rp "按回车键返回..." _
        return 1
    fi

    if [[ "$subcmd" == "unban" && -n "$target_ip" ]]; then
        if fail2ban-client set sshd unbanip "$target_ip" >/dev/null 2>&1; then
            msg_ok "已从 Fail2ban sshd 封禁列表中解封 IP: ${BOLD}${GREEN}${target_ip}${NC}"
        else
            msg_err "解封失败，请确认 IP (${target_ip}) 是否在当前 sshd 封禁列表中。"
        fi
        return 0
    fi

    if [[ "$subcmd" == "list" ]]; then
        fail2ban-client status sshd 2>/dev/null || msg_warn "未检测到 sshd jail。"
        return 0
    fi

    while true; do
        print_banner
        echo -e "${BOLD}${CYAN}🛡️【Fail2ban SSH 封禁记录与快速解封】${NC}\n"
        fail2ban-client status sshd 2>/dev/null || echo "  (未检测到 sshd jail)"
        echo ""
        echo "=========================================================================="
        read -rp "输入要解封的 IP 地址 (输入 all 解封全部，或直接回车返回): " unban_input
        unban_input=$(printf '%s' "$unban_input" | tr -d '[:space:]')
        if [[ -z "$unban_input" ]]; then
            return 0
        elif [[ "$unban_input" == "all" ]]; then
            fail2ban-client unban --all >/dev/null 2>&1 && msg_ok "已解封全部被封禁的 IP！" || msg_warn "解封操作返回非零。"
            sleep 1
        else
            if fail2ban-client set sshd unbanip "$unban_input" >/dev/null 2>&1; then
                msg_ok "已成功解封 IP: ${BOLD}${GREEN}${unban_input}${NC}"
            else
                msg_warn "解封失败：请核实 ${unban_input} 是否处于封禁列表中。"
            fi
            sleep 1
        fi
    done
}

# 实测 VLESS-XHTTP (Cloudflare CDN) 端到端回源状态 (识别 400 贯通 / 302 Zero Trust 拦截 / 526 证书异常等)
probe_xhttp_cdn_endpoint() {
    local host="$1"
    local port="${2:-8443}"
    local path="${3:-/xhttp}"

    [[ -n "$host" ]] || return 1
    command -v curl >/dev/null 2>&1 || return 1

    [[ "$path" != /* ]] && path="/${path}"
    local probe_path="${path%/}/"
    local url="https://${host}:${port}${probe_path}"

    local hdr=""
    hdr=$(curl -sS4I --max-time 6 "$url" 2>/dev/null | tr -d '\r' || true)

    local status_code="" location="" cf_ray="" cf_mitigated=""
    status_code=$(printf '%s\n' "$hdr" | awk 'toupper($1) ~ /^HTTP\// { print $2; exit }')
    location=$(printf '%s\n' "$hdr" | awk 'BEGIN{IGNORECASE=1} /^location:/ { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }')
    cf_ray=$(printf '%s\n' "$hdr" | awk 'BEGIN{IGNORECASE=1} /^cf-ray:/ { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }')
    cf_mitigated=$(printf '%s\n' "$hdr" | awk 'BEGIN{IGNORECASE=1} /^cf-mitigated:/ { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }')

    case "$status_code" in
        400)
            if [[ -n "$cf_ray" ]]; then
                msg_ok "XHTTP-CDN 回源实测贯通 ✅ (${url} -> HTTP 400 | 已过 Cloudflare CDN)"
            else
                msg_ok "XHTTP 入口实测可达 ✅ (${url} -> HTTP 400 | 提示: 未检测到 CF-Ray，当前可能为灰云直连)"
            fi
            return 0
            ;;
        301|302|303|307|308)
            if [[ "${location,,}" == *"cloudflareaccess.com"* ]]; then
                msg_warn "XHTTP-CDN 被 Cloudflare Zero Trust Access 拦截 (HTTP ${status_code} -> ${location})！请为 ${host} 添加 Access Bypass (Everyone)。"
            else
                msg_warn "XHTTP-CDN 返回重定向 (HTTP ${status_code}${location:+ -> ${location}})！Mihomo 不跟随重定向，请检查 Cloudflare Redirect/Page Rules 或 Workers 路由。"
            fi
            return 1
            ;;
        526)
            msg_warn "XHTTP-CDN 返回 Cloudflare 526 (源站证书校验失败)！请确认证书 SAN 覆盖 ${host} 且 Cloudflare SSL/TLS 为 Full (strict)。"
            return 1
            ;;
        521|522|525)
            msg_warn "XHTTP-CDN 返回 Cloudflare ${status_code} (无法连通源站 ${port}/tcp 或 TLS 握手失败)，请检查云安全组与 UFW 是否放行 ${port}/tcp。"
            return 1
            ;;
        403)
            msg_warn "XHTTP-CDN 返回 HTTP 403${cf_mitigated:+ (cf-mitigated: ${cf_mitigated})}，可能被 Cloudflare WAF / Bot Fight Mode 拦截，请为 ${host} 放行规则。"
            return 1
            ;;
        404)
            msg_warn "XHTTP-CDN 返回 HTTP 404 (${url})，请核对 XHTTP Path、监听端口 (${port}) 与 Cloudflare 路由是否一致。"
            return 1
            ;;
        ""|000)
            msg_warn "XHTTP-CDN 探测超时或 TLS 握手失败 (${url})，请检查 DNS 解析、云安全组 ${port}/tcp 及证书状态。"
            return 1
            ;;
        *)
            msg_warn "XHTTP-CDN 探测返回异常状态码 HTTP ${status_code} (${url})，正常穿透 Xray 应返回 400。"
            return 1
            ;;
    esac
}

run_node_diagnostics() {
    local call_mode="${1:-menu}"
    print_banner
    echo -e "${BOLD}${CYAN}🩺【NodeWizard 节点连通性与安全基线体检】${NC}\n"

    # 1. 公网 IPv4 / IPv6 出口检测
    echo -e "${BOLD}${BLUE}1. 出站网络与 IPv6 防泄露实测${NC}"
    local out_v4 out_v6
    out_v4=$(curl -fsSL4 --max-time 4 https://api.ipify.org 2>/dev/null | tr -d '[:space:]' || echo "探测失败")
    out_v6=$(curl -fsSL6 --max-time 3 https://api64.ipify.org 2>/dev/null | tr -d '[:space:]' || echo "")
    echo -e "  本机出站 IPv4     : ${BOLD}${CYAN}${out_v4}${NC}"
    if [[ -n "$out_v6" && "$out_v6" == *:* ]]; then
        echo -e "  本机出站 IPv6     : ${BOLD}${YELLOW}${out_v6}${NC} (本机具备 IPv6 出站连通性)"
    else
        echo -e "  本机出站 IPv6     : ${BOLD}${GREEN}不可达 / 已封堵 (零 IPv6 泄露风险)${NC}"
    fi

    # 2. Xray 服务、配置、证书、多协议、源站与 WARP 真实出口核验
    echo -e "\n${BOLD}${BLUE}2. Xray 核心、真证书、多协议与 WARP 实测核验${NC}"
    if systemctl is-active --quiet xray 2>/dev/null; then
        local x_port x_target
        x_port=$(jq -r '.inbounds[0].port // 443' /usr/local/etc/xray/config.json 2>/dev/null || echo "443")
        x_target=$(jq -r '.inbounds[0].streamSettings.realitySettings.target // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        if ss -tlnp 2>/dev/null | grep -qE ":${x_port}[[:space:]].*xray"; then
            msg_ok "Xray 正在监听 ${x_port}/tcp (VLESS-Reality 进程活跃)"
        else
            msg_warn "Xray 服务为 active，但未检测到监听 ${x_port}/tcp，请检查日志！"
        fi
        if xray run -test -c /usr/local/etc/xray/config.json >/dev/null 2>&1; then
            chown -R xray:xray /var/log/xray 2>/dev/null || true
            msg_ok "Xray 配置文件语法与路由规则校验通过"
        else
            msg_err "Xray 配置文件校验失败！"
        fi

        # ACME 真证书有效期核验
        if has_valid_tls_cert; then
            local diag_cdom diag_cdays diag_csans
            diag_cdom=$(get_cert_primary_domain)
            diag_cdays=$(get_cert_days_left)
            diag_csans=$(get_cert_san_list)
            if [[ -n "$diag_cdays" && "$diag_cdays" =~ ^[0-9]+$ ]] && (( diag_cdays < 15 )); then
                msg_warn "ACME TLS 真证书即将到期 (${diag_cdom} | 仅剩 ${diag_cdays} 天)，建议运行 nw cert 强制续签！"
            else
                msg_ok "ACME TLS 真证书有效 (${diag_cdom} | 剩余 ${diag_cdays:-?} 天 | SAN: ${diag_csans:-$diag_cdom})"
            fi
        elif [[ "$(state_get hy2_enabled false)" == "true" ]]; then
            msg_err "Hysteria2 处于启用状态，但未检测到有效 TLS 证书，请运行 nw cert 重新签发！"
        fi

        # Hysteria2 入站 UDP 监听、缓冲区与端口跳跃核验
        local diag_hy2_port
        diag_hy2_port=$(jq -r '.inbounds[] | select(.tag=="hysteria2-in") | .port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        if [[ -n "$diag_hy2_port" ]]; then
            if ss -ulnp 2>/dev/null | grep -qE ":${diag_hy2_port}[[:space:]].*xray"; then
                msg_ok "Xray Hysteria2 正在监听 ${diag_hy2_port}/udp (QUIC 活跃)"
            else
                msg_warn "配置包含 hysteria2-in (${diag_hy2_port}/udp)，但未检测到 UDP 监听，请检查日志！"
            fi
            local cur_rmem cur_wmem
            cur_rmem=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "0")
            cur_wmem=$(sysctl -n net.core.wmem_max 2>/dev/null || echo "0")
            if [[ "$cur_rmem" =~ ^[0-9]+$ && "$cur_wmem" =~ ^[0-9]+$ ]] && (( cur_rmem >= 8388608 && cur_wmem >= 8388608 )); then
                msg_ok "内核 UDP 缓冲区充足 (rmem_max=${cur_rmem}, wmem_max=${cur_wmem} >= 8MB)"
            else
                msg_warn "内核 UDP 缓冲区偏小 (rmem_max=${cur_rmem}, wmem_max=${cur_wmem})，建议重新运行 nw hy2 或 tcpfit 调优"
            fi
            local diag_hop
            diag_hop=$(state_get "hy2_hop_range" "")
            if [[ -n "$diag_hop" ]]; then
                if command -v nft >/dev/null 2>&1 && nft list table inet nodewizard_hy2 >/dev/null 2>&1; then
                    msg_ok "nftables UDP 端口跳跃已激活 (${diag_hop}/udp -> :${diag_hy2_port})"
                else
                    msg_warn "已配置端口跳跃 (${diag_hop})，但未检测到 nftables 表 inet nodewizard_hy2，请检查 nodewizard-hy2-hop.service"
                fi
            fi
        fi

        # VLESS-XHTTP 入站监听、CDN 证书域名覆盖与 Cloudflare 端到端回源探测
        local diag_xh_port
        diag_xh_port=$(jq -r '.inbounds[] | select(.tag=="vless-xhttp-in") | .port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        if [[ -n "$diag_xh_port" ]]; then
            local diag_xh_mode diag_xh_host diag_xh_path
            diag_xh_mode=$(state_get "xhttp_mode" "cdn")
            diag_xh_host=$(state_get "xhttp_host" "")
            diag_xh_path=$(jq -r '.inbounds[] | select(.tag=="vless-xhttp-in") | .streamSettings.xhttpSettings.path // empty' /usr/local/etc/xray/config.json 2>/dev/null || true)
            [[ -z "$diag_xh_path" ]] && diag_xh_path=$(state_get "xhttp_path" "/xhttp")
            if ss -tlnp 2>/dev/null | grep -qE ":${diag_xh_port}[[:space:]].*xray"; then
                msg_ok "Xray VLESS-XHTTP 正在监听 ${diag_xh_port}/tcp (模式: ${diag_xh_mode}${diag_xh_host:+ | Host: ${diag_xh_host}})"
            else
                msg_warn "配置包含 vless-xhttp-in (${diag_xh_port}/tcp)，但未检测到 TCP 监听，请检查日志！"
            fi
            if [[ "$diag_xh_mode" == "cdn" && -n "$diag_xh_host" ]]; then
                if cert_covers_domain "$diag_xh_host"; then
                    msg_ok "TLS 真证书 SAN 已覆盖 XHTTP-CDN 域名 (${diag_xh_host})，满足 Cloudflare Full (strict)"
                else
                    msg_warn "当前 TLS 证书未覆盖 XHTTP-CDN 域名 (${diag_xh_host})，Cloudflare Full (strict) 回源将报 526！请运行 nw cert 合并签发。"
                fi
                probe_xhttp_cdn_endpoint "$diag_xh_host" "$diag_xh_port" "$diag_xh_path" || true
            fi
        fi

        if [[ -n "$x_target" ]]; then
            probe_reality_target "$x_target" || true
        fi
        if grep -q '"tag": "warp"' /usr/local/etc/xray/config.json 2>/dev/null; then
            local w_priv w_v4 w_peer w_res w_ep w_exit_ip=""
            w_priv=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.secretKey // empty' /usr/local/etc/xray/config.json 2>/dev/null)
            w_v4=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.address[0] // empty' /usr/local/etc/xray/config.json 2>/dev/null)
            w_peer=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.peers[0].publicKey // empty' /usr/local/etc/xray/config.json 2>/dev/null)
            w_ep=$(jq -r '.outbounds[] | select(.tag=="warp") | .settings.peers[0].endpoint // "162.159.192.1:2408"' /usr/local/etc/xray/config.json 2>/dev/null)
            w_res=$(jq -c '.outbounds[] | select(.tag=="warp") | .settings.reserved // [0,0,0]' /usr/local/etc/xray/config.json 2>/dev/null)
            msg_info "正在实测 WARP 隧道连通性 (Endpoint: ${w_ep})..."
            if w_exit_ip=$(probe_warp_endpoint "$w_priv" "$w_v4" "$w_peer" "$w_res" "$w_ep"); then
                msg_ok "WARP 隧道实测可用 ✅ (Endpoint: ${w_ep} | 真实出口 IP: ${CYAN}${w_exit_ip}${NC})"
            else
                msg_warn "当前 WARP Endpoint (${w_ep}) 探测超时！正在尝试自动寻找可用备用 Endpoint..."
                local alt_res=""
                if alt_res=$(select_best_warp_endpoint "$w_priv" "$w_v4" "$w_peer" "$w_res" "$w_ep"); then
                    local best_ep="${alt_res%%|*}" best_ip="${alt_res##*|}"
                    msg_ok "发现可用备用 Endpoint: ${BOLD}${GREEN}${best_ep}${NC} (出口 IP: ${best_ip})，建议重新应用配置或切换。"
                    state_set "warp_endpoint" "$best_ep"
                else
                    msg_warn "全部备选 WARP Endpoint 均探测超时，当前机房可能阻断了 Cloudflare WARP UDP 流量。"
                fi
            fi
        else
            msg_warn "当前配置未启用 WARP 兜底出站"
        fi
    else
        msg_warn "Xray 服务未安装或未处于运行状态"
    fi

    # 3. SSH / UFW / Fail2ban / 自动更新安全防线核验
    echo -e "\n${BOLD}${BLUE}3. 安全防线实时状态${NC}"
    local eff_port eff_root eff_pwd
    eff_port=$(get_current_ssh_port)
    eff_root=$(get_effective_sshd_opt "permitrootlogin")
    eff_pwd=$(get_effective_sshd_opt "passwordauthentication")
    echo -e "  SSH 生效配置      : Port=${BOLD}${eff_port}${NC} | PermitRootLogin=${BOLD}${eff_root:-未知}${NC} | PasswordAuth=${BOLD}${eff_pwd:-未知}${NC}"
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -qw "active"; then
        msg_ok "UFW 防火墙运行中"
    else
        msg_warn "UFW 防火墙未启用"
    fi
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
        local f2b_summary
        f2b_summary=$(fail2ban-client status sshd 2>/dev/null | grep -E 'Currently failed|Total failed|Currently banned|Total banned' | sed 's/^[[:space:]]*/    /' || true)
        msg_ok "Fail2ban sshd 守卫运行中："
        [[ -n "$f2b_summary" ]] && echo "$f2b_summary"
    else
        msg_warn "Fail2ban 未运行 (可运行 nw patch 尝试自动修复)"
    fi

    echo ""
    echo "=========================================================================="
    if [[ "$call_mode" != "cli" ]]; then
        read -rp "体检完成。按回车键返回..." _
    fi
}

view_service_logs() {
    local call_mode="${1:-menu}"
    print_banner
    echo -e "${BOLD}${CYAN}📜【Xray 错误日志与 Fail2ban 实时记录】${NC}\n"

    echo -e "${BOLD}${BLUE}1. Xray 最近 25 条错误日志 (/var/log/xray/error.log)${NC}"
    if [[ -s /var/log/xray/error.log ]]; then
        tail -n 25 /var/log/xray/error.log
    else
        echo -e "  ${GREEN}(暂无错误日志或日志文件为空)${NC}"
    fi

    echo -e "\n${BOLD}${BLUE}2. systemd xray.service 最近 15 条事件${NC}"
    journalctl -u xray -n 15 --no-pager 2>/dev/null || echo "  (无法读取 journalctl)"

    echo -e "\n${BOLD}${BLUE}3. Fail2ban sshd 封禁明细${NC}"
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
        fail2ban-client status sshd 2>/dev/null || echo "  (未检测到 sshd jail)"
    else
        echo -e "  ${YELLOW}Fail2ban 未运行${NC}"
    fi

    echo ""
    echo "=========================================================================="
    if [[ "$call_mode" != "cli" ]]; then
        read -rp "查看完毕。按回车键返回..." _
    fi
}

manage_diagnostics_menu() {
    while true; do
        print_banner
        echo -e "${BOLD}${CYAN}🩺【节点体检、日志诊断与 Fail2ban 封禁管理中心】${NC}\n"
        echo -e "  ${BOLD}[1]${NC} ${GREEN}⚡ 运行一键节点体检 (出站 IP / 证书 / Hysteria2 / Reality 测速 / WARP 实测 / Fail2ban)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${CYAN}📜 查看 Xray 错误日志与 Fail2ban 封禁记录${NC}"
        echo -e "  ${BOLD}[3]${NC} ${YELLOW}🛡️ Fail2ban 封禁列表管理与一键解封 IP (nw ban)${NC}"
        echo -e "  ${BOLD}[0]${NC} 返回上级主菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-3] (默认 1): " diag_choice
        diag_choice=${diag_choice:-1}
        case "$diag_choice" in
            1) run_node_diagnostics "menu" ;;
            2) view_service_logs "menu" ;;
            3) manage_fail2ban_bans "menu" ;;
            0) return ;;
            *) msg_warn "输入无效，请重新选择。"; sleep 1 ;;
        esac
    done
}
