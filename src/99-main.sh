# ── 7. 调度入口与交互主菜单 ──────────────────────────────────────────────────
run_full_deployment() {
    install_dependencies
    setup_user_and_ssh
    setup_firewall_and_security "true"
    setup_system_base_and_tcpfit
    configure_ipv6_policy
    select_reality_target
    setup_xray_and_warp || return 1
    echo ""
    read -rp "是否顺便启用 Xray 原生 Hysteria2 (443/udp 高速协议，需 ACME 真证书)？[y/N] (默认 N，随时可通过 nw hy2 开启): " enable_hy2_now
    if [[ "${enable_hy2_now:-N}" =~ ^[Yy]$ ]]; then
        configure_hysteria2_interactive "deploy" || true
    fi
    optional_community_extensions
    generate_client_configs
}

run_security_only() {
    install_dependencies
    setup_user_and_ssh
    setup_firewall_and_security "false"
    setup_system_base_and_tcpfit
    msg_ok "系统安全与 SSH 端口加固完成！"
}

run_proxy_only() {
    install_dependencies
    configure_ipv6_policy
    select_reality_target
    setup_xray_and_warp || return 1
    echo ""
    read -rp "是否顺便启用 Xray 原生 Hysteria2 (443/udp 高速协议，需 ACME 真证书)？[y/N] (默认 N，随时可通过 nw hy2 开启): " enable_hy2_now
    if [[ "${enable_hy2_now:-N}" =~ ^[Yy]$ ]]; then
        configure_hysteria2_interactive "deploy" || true
    fi
    generate_client_configs
}

main() {
    check_environment "$@"

    if [[ "${1:-}" =~ ^(version|-v|--version)$ ]]; then
        local r_v
        r_v=$(get_remote_version)
        echo -e "${BOLD}${CYAN}NodeWizard${NC} 本地版本: ${BOLD}${GREEN}${NW_VERSION}${NC} (${NW_UPDATED}) | 云端最新: ${BOLD}${YELLOW}${r_v}${NC}"
        exit 0
    fi

    if [[ "${1:-}" =~ ^(help|-h|--help)$ ]]; then
        echo -e "${BOLD}${CYAN}NodeWizard (${NW_VERSION}) 快捷命令行用法:${NC}"
        echo -e "  ${GREEN}nw${NC} / ${GREEN}nodewiz${NC}          启动交互式主菜单"
        echo -e "  ${GREEN}nw status${NC}             直接查看当前节点配置巡检看板"
        echo -e "  ${GREEN}nw link [--qr]${NC}        提取版本自适应的 Clash Meta / VLESS / Hysteria2 / XHTTP 链接 (可选 --qr)"
        echo -e "  ${GREEN}nw cert${NC}               ACME 真证书管理 (Cloudflare API DNS-01 首选 / HTTP-01 备用 / 自动续签)"
        echo -e "  ${GREEN}nw hy2${NC}                管理 Xray 原生 Hysteria2 (443/udp + 可选 Salamander 混淆 / 端口跳跃)"
        echo -e "  ${GREEN}nw xhttp${NC}              管理 VLESS + XHTTP (8443/tcp Cloudflare CDN 急救通道 / Reality 备用)"
        echo -e "  ${GREEN}nw proto${NC}              打开多协议扩展与真证书聚合管理中心"
        echo -e "  ${GREEN}nw domain${NC}             配置/补录绑定域名、节点别名与 Clash 中继节点名"
        echo -e "  ${GREEN}nw patch${NC}              老机零断连基座热补丁 (同步 Fail2ban/自动安全更新/防泛洪/旧备份权限)"
        echo -e "  ${GREEN}nw test${NC}               运行节点实时体检 (出站 IP / 证书 / Hy2 / XHTTP / 源站测速 / WARP / 安全防线)"
        echo -e "  ${GREEN}nw log${NC}                查看 Xray 错误日志与 Fail2ban 封禁状态"
        echo -e "  ${GREEN}nw ban [list|unban IP]${NC}查看 Fail2ban 封禁列表或一键解封指定 IP"
        echo -e "  ${GREEN}nw upgrade [classic|latest]${NC} 热升级 Xray 核心轨道 + 老机基座热补丁 + 无损配置迁移"
        echo -e "  ${GREEN}nw update${NC}             从 GitHub 官方源同步更新 NodeWizard (附 SHA256 校验)"
        echo -e "  ${GREEN}nw -v${NC}                 查看本地与云端最新脚本版本号"
        exit 0
    fi

    if [[ "${1:-}" =~ ^(update|-u)$ ]]; then
        update_script
        exit 0
    fi

    detect_node_geo

    case "${1:-}" in
        status|check|-s)
            audit_node_status "cli"
            exit 0
            ;;
        link|links|sub|-l)
            local qr_cli="false"
            [[ "${2:-}" =~ ^(--qr|-q|qr)$ ]] && qr_cli="true"
            view_client_configs "cli" "$qr_cli"
            exit 0
            ;;
        cert|ssl|tls)
            manage_cert_menu "cli"
            exit 0
            ;;
        hy2|hysteria|hysteria2)
            manage_hysteria2_menu "cli"
            exit 0
            ;;
        xhttp|splithttp|cdn)
            manage_xhttp_menu "cli"
            exit 0
            ;;
        proto|protocols)
            manage_protocols_menu
            exit 0
            ;;
        domain|profile|alias)
            manage_node_profile "cli"
            exit 0
            ;;
        patch|hotfix)
            apply_base_patches "cli"
            exit 0
            ;;
        test|diag|doctor|-t)
            run_node_diagnostics "cli"
            exit 0
            ;;
        log|logs)
            view_service_logs "cli"
            exit 0
            ;;
        ban|f2b)
            if [[ "${2:-}" == "unban" && -n "${3:-}" ]]; then
                manage_fail2ban_bans "unban" "$3"
            elif [[ "${2:-}" == "list" || -z "${2:-}" ]]; then
                manage_fail2ban_bans "list"
            else
                manage_fail2ban_bans "menu"
            fi
            exit 0
            ;;
        upgrade|-U)
            local cli_track=""
            if [[ "${2:-}" =~ ^(classic|26\.7\.28|v26\.7\.28)$ ]]; then
                cli_track="classic"
            elif [[ "${2:-}" =~ ^(latest|pqc)$ ]]; then
                cli_track="latest"
            fi
            upgrade_xray_core_and_migrate "cli" "$cli_track"
            exit 0
            ;;
    esac

    while true; do
        print_banner
        echo -e "当前节点定位: ${BOLD}${NODE_FLAG} ${NODE_COUNTRY} - ${NODE_CITY}${NC} (IP: ${CYAN}${SERVER_IP}${NC})"
        echo -e "全局快捷指令: 随时输入 ${BOLD}${GREEN}nw${NC} / ${BOLD}${GREEN}nodewiz${NC} (支持 ${CYAN}status / link / cert / hy2 / xhttp / domain / patch / test / log / ban / upgrade / update${NC})\n"
        echo -e "请选择操作模式："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🚀 一键开启 NodeWizard 全自动交付 (基座加固 + Xray + WARP + 订阅)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${CYAN}🔍 巡检当前节点配置状态 (查看已配端口/用户/防火墙/BBR/证书/代理状态)${NC}"
        echo -e "  ${BOLD}[3]${NC} 🛡️ 仅执行系统安全与 SSH 端口加固 (用户/密钥/防火墙/Fail2ban)"
        echo -e "  ${BOLD}[4]${NC} ⚡ 仅安装 / 重构 Xray-Reality 核心与 WARP 路由矩阵"
        echo -e "  ${BOLD}[5]${NC} ${YELLOW}📋 查看当前客户端节点配置与订阅链接 (Clash Meta / VLESS / Hy2 / XHTTP / 二维码)${NC}"
        echo -e "  ${BOLD}[6]${NC} ${MAGENTA}🌐 IPv6 双栈治理与出站策略管理 (内核阻断/代理阻断/WARP代付/一键恢复)${NC}"
        echo -e "  ${BOLD}[7]${NC} ${BLUE}🔄 更新与维护中心 (双轨切换 / 老机热补丁 / 域名补录 / 日志开关 / 脚本更新)${NC}"
        echo -e "  ${BOLD}[8]${NC} ${GREEN}🩺 节点实时体检、日志诊断与 Fail2ban 解封 (证书 / Hy2 / XHTTP / 源站 / WARP)${NC}"
        echo -e "  ${BOLD}[9]${NC} ${CYAN}🚀 多协议扩展与 ACME 真证书管理 (Hysteria2 / VLESS-XHTTP CDN / 真证书)${NC}"
        echo -e "  ${BOLD}[0]${NC} 退出 NodeWizard"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-9] (默认 1): " main_opt
        main_opt=${main_opt:-1}

        case "$main_opt" in
            1) run_full_deployment; break ;;
            2) audit_node_status ;;
            3) run_security_only; break ;;
            4) run_proxy_only; break ;;
            5) view_client_configs ;;
            6) manage_ipv6_menu ;;
            7) manage_update_menu ;;
            8) manage_diagnostics_menu ;;
            9) manage_protocols_menu ;;
            0)
                echo -e "\n已退出 NodeWizard。后续随时输入 ${BOLD}${GREEN}nw${NC} 即可再次唤醒！"
                exit 0
                ;;
            *)
                msg_warn "输入无效，请重新选择。"
                sleep 1
                ;;
        esac
    done
}

main "$@"
