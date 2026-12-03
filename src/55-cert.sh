# ── 4.5 双模式 ACME 真证书管理模块 (Cloudflare DNS-01 首选 / HTTP-01 备用) ─────
# 证书存放于 /usr/local/etc/xray/certs/ (root:xray 0640)，与 state.json/CF Token (0600 root:root) 权限彻底隔离

ACME_BIN="/root/.acme.sh/acme.sh"

has_valid_tls_cert() {
    [[ -s "$CERT_FULLCHAIN" && -s "$CERT_PRIVKEY" ]] || return 1
    command -v openssl >/dev/null 2>&1 || return 0
    openssl x509 -in "$CERT_FULLCHAIN" -noout -checkend 86400 >/dev/null 2>&1
}

get_cert_primary_domain() {
    if [[ -s "$CERT_FULLCHAIN" ]] && command -v openssl >/dev/null 2>&1; then
        local cn
        cn=$(openssl x509 -in "$CERT_FULLCHAIN" -noout -subject 2>/dev/null | sed -n 's/.*CN[[:space:]]*=[[:space:]]*//p' | cut -d',' -f1 | tr -d '[:space:]' || echo "")
        if [[ -n "$cn" ]]; then
            echo "$cn"
            return 0
        fi
    fi
    state_get "cert_domain" ""
}

get_cert_san_list() {
    if [[ -s "$CERT_FULLCHAIN" ]] && command -v openssl >/dev/null 2>&1; then
        openssl x509 -in "$CERT_FULLCHAIN" -noout -ext subjectAltName 2>/dev/null \
            | grep -oE 'DNS:[^, ]+' | sed 's/^DNS://' | paste -sd ', ' - || echo ""
    else
        echo ""
    fi
}

get_cert_days_left() {
    if [[ -s "$CERT_FULLCHAIN" ]] && command -v openssl >/dev/null 2>&1; then
        local end_str end_ts now_ts
        end_str=$(openssl x509 -in "$CERT_FULLCHAIN" -noout -enddate 2>/dev/null | cut -d'=' -f2 || echo "")
        if [[ -n "$end_str" ]]; then
            end_ts=$(date -d "$end_str" +%s 2>/dev/null || echo "0")
            now_ts=$(date +%s)
            if (( end_ts > 0 )); then
                echo $(( (end_ts - now_ts) / 86400 ))
                return 0
            fi
        fi
    fi
    echo ""
}

get_cert_issuer() {
    if [[ -s "$CERT_FULLCHAIN" ]] && command -v openssl >/dev/null 2>&1; then
        openssl x509 -in "$CERT_FULLCHAIN" -noout -issuer 2>/dev/null | sed -n 's/.*O[[:space:]]*=[[:space:]]*//p' | cut -d',' -f1 || echo "未知"
    else
        echo "未知"
    fi
}

# 检查给定 SAN 列表 (逗号分隔，支持 *.domain 泛域名) 是否覆盖目标域名
domain_matches_san_list() {
    local target="${1,,}"
    local san_csv="${2,,}"
    [[ -n "$target" && -n "$san_csv" ]] || return 1

    local IFS=','
    local entry
    for entry in $san_csv; do
        entry=$(printf '%s' "$entry" | tr -d '[:space:]')
        [[ -z "$entry" ]] && continue
        if [[ "$entry" == "$target" ]]; then
            return 0
        fi
        # RFC 6125 单级通配符匹配: *.example.com 匹配 a.example.com，不匹配 a.b.example.com 或 example.com
        if [[ "$entry" == \*.* ]]; then
            local suffix="${entry#\*.}"
            if [[ "$target" == *."$suffix" ]]; then
                local prefix="${target%."$suffix"}"
                if [[ -n "$prefix" && "$prefix" != *.* ]]; then
                    return 0
                fi
            fi
        fi
    done
    return 1
}

cert_covers_domain() {
    local target="$1"
    has_valid_tls_cert || return 1
    local sans primary
    sans=$(get_cert_san_list)
    primary=$(get_cert_primary_domain)
    domain_matches_san_list "$target" "${sans}${sans:+,}${primary}"
}

ensure_cert_permissions() {
    getent group xray >/dev/null 2>&1 || groupadd -r xray 2>/dev/null || true
    mkdir -p "$CERT_DIR"
    chown root:xray "$CERT_DIR" 2>/dev/null || true
    chmod 750 "$CERT_DIR" 2>/dev/null || true
    if [[ -f "$CERT_FULLCHAIN" ]]; then
        chown root:xray "$CERT_FULLCHAIN" 2>/dev/null || true
        chmod 640 "$CERT_FULLCHAIN" 2>/dev/null || true
    fi
    if [[ -f "$CERT_PRIVKEY" ]]; then
        chown root:xray "$CERT_PRIVKEY" 2>/dev/null || true
        chmod 640 "$CERT_PRIVKEY" 2>/dev/null || true
    fi
}

# 校验邮箱域名是否具备合法公网后缀 (防止 VPS 主机名/nodewizard.local 触发 Let's Encrypt invalidContact 400 错误)
is_valid_acme_email() {
    local email="${1,,}"
    [[ "$email" =~ ^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$ ]] || return 1
    local domain="${email#*@}"
    case "$domain" in
        *.local|*.localhost|*.lan|*.internal|*.home|*.invalid|*.test|*.example|localhost)
            return 1
            ;;
    esac
    return 0
}

# 依据目标真域名推导合法 ACME 联系邮箱，并自动修复 /root/.acme.sh/account.conf 中残留的非法 ACCOUNT_EMAIL
ensure_acme_valid_account_email() {
    local primary_domain="${1:-}"
    local acct_conf="${ACME_ACCOUNT_CONF:-/root/.acme.sh/account.conf}"
    local clean_dom="${primary_domain#\*.}"

    local fallback_email=""
    local saved_email
    saved_email=$(state_get "acme_email" "")
    if is_valid_acme_email "$saved_email"; then
        fallback_email="$saved_email"
    elif [[ -n "$clean_dom" ]] && is_valid_acme_email "admin@${clean_dom}"; then
        fallback_email="admin@${clean_dom}"
    fi

    if [[ -f "$acct_conf" ]]; then
        local cur_email
        cur_email=$(grep -m1 '^ACCOUNT_EMAIL=' "$acct_conf" 2>/dev/null | cut -d'=' -f2- | tr -d "'\"[:space:]" || echo "")
        if ! is_valid_acme_email "$cur_email" && [[ -n "$fallback_email" ]]; then
            local tmp_acct="${acct_conf}.nw_tmp.$$"
            grep -v '^ACCOUNT_EMAIL=' "$acct_conf" > "$tmp_acct" 2>/dev/null || true
            printf "ACCOUNT_EMAIL='%s'\n" "$fallback_email" >> "$tmp_acct"
            mv -f "$tmp_acct" "$acct_conf"
            chmod 600 "$acct_conf" 2>/dev/null || true
            msg_info "已自动修正 acme.sh 账户联系邮箱为合法公网域名: ${fallback_email}"
        fi
    fi

    if [[ -n "$fallback_email" ]]; then
        state_set "acme_email" "$fallback_email"
    fi
}

ensure_acmesh_installed() {
    local primary_domain="${1:-}"
    if [[ -x "$ACME_BIN" ]]; then
        ensure_acme_valid_account_email "$primary_domain"
        return 0
    fi
    msg_info "正在安装轻量 ACME 自动签发与续签引擎 (acme.sh)..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >/dev/null 2>&1 || true
    apt-get install -y -qq curl socat cron openssl ca-certificates >/dev/null 2>&1 || true
    systemctl enable --now cron >/dev/null 2>&1 || true

    local acme_email clean_dom="${primary_domain#\*.}"
    acme_email=$(state_get "acme_email" "")
    if ! is_valid_acme_email "$acme_email"; then
        if [[ -n "$clean_dom" ]] && is_valid_acme_email "admin@${clean_dom}"; then
            acme_email="admin@${clean_dom}"
        else
            acme_email=""
        fi
    fi

    local -a install_args=()
    [[ -n "$acme_email" ]] && install_args=("email=${acme_email}")

    if curl -fsSL --max-time 20 https://get.acme.sh | sh -s "${install_args[@]}" >/dev/null 2>&1; then
        if [[ -x "$ACME_BIN" ]]; then
            "$ACME_BIN" --set-default-ca --server letsencrypt >/dev/null 2>&1 || true
            "$ACME_BIN" --upgrade --auto-upgrade >/dev/null 2>&1 || true
            ensure_acme_valid_account_email "$primary_domain"
            msg_ok "acme.sh 安装就绪 (默认 CA: Let's Encrypt，已开启自动续签计划任务)"
            return 0
        fi
    fi
    msg_err "acme.sh 安装失败，请检查网络连接。"
    return 1
}

install_issued_cert_to_xray() {
    local primary_domain="$1"
    ensure_cert_permissions
    local reload_cmd="chown root:xray ${CERT_FULLCHAIN} ${CERT_PRIVKEY} && chmod 640 ${CERT_FULLCHAIN} ${CERT_PRIVKEY} && systemctl reload-or-restart xray"
    if "$ACME_BIN" --install-cert -d "$primary_domain" --ecc \
        --fullchain-file "$CERT_FULLCHAIN" \
        --key-file "$CERT_PRIVKEY" \
        --reloadcmd "$reload_cmd" >/dev/null 2>&1; then
        ensure_cert_permissions
        return 0
    fi
    return 1
}

issue_cert_cloudflare_dns01() {
    local primary_domain="$1"
    local extra_domains_csv="${2:-}"

    ensure_acmesh_installed "$primary_domain" || return 1

    # 读取或引导输入最小权限 Cloudflare API Token (仅需 Zone:DNS:Edit)
    local saved_cf_token=""
    if [[ -f "$CF_ENV_FILE" ]]; then
        saved_cf_token=$(grep -m1 '^CF_Token=' "$CF_ENV_FILE" 2>/dev/null | cut -d'=' -f2- | tr -d '"' || echo "")
    fi

    local cf_token="$saved_cf_token"
    if [[ -n "$saved_cf_token" ]]; then
        local masked_tok="${saved_cf_token:0:4}****${saved_cf_token: -4}"
        echo -e "  检测到已保存 Cloudflare API Token: ${BOLD}${GREEN}${masked_tok}${NC}"
        read -rp "是否直接复用已有 Cloudflare API Token？[Y/n] (默认 Y): " reuse_cf
        reuse_cf=${reuse_cf:-Y}
        if [[ ! "$reuse_cf" =~ ^[Yy]$ ]]; then
            cf_token=""
        fi
    fi

    if [[ -z "$cf_token" ]]; then
        echo ""
        echo -e "${YELLOW}💡 提示: 请在 Cloudflare 控制台 -> My Profile -> API Tokens 创建最小权限 Token：${NC}"
        echo -e "   权限只需选择 ${CYAN}Zone -> DNS -> Edit${NC}，资源范围仅限定为你的域名即可。"
        read -rsp "请粘贴 Cloudflare API Token (输入不回显): " cf_token
        echo ""
        cf_token=$(printf '%s' "$cf_token" | tr -d '[:space:]')
        if [[ -z "$cf_token" ]]; then
            msg_err "Cloudflare API Token 不能为空，已中止签发。"
            return 1
        fi
        mkdir -p "$STATE_DIR"
        chmod 700 "$STATE_DIR"
        printf 'CF_Token="%s"\n' "$cf_token" > "$CF_ENV_FILE"
        chmod 600 "$CF_ENV_FILE"
        msg_ok "Cloudflare API Token 已加密限权保存至 ${CF_ENV_FILE} (0600)"
    fi

    local -a domain_args=("-d" "$primary_domain")
    if [[ -n "$extra_domains_csv" ]]; then
        local IFS=','
        local d
        for d in $extra_domains_csv; do
            d=$(printf '%s' "$d" | tr -d '[:space:]')
            if [[ -n "$d" && "$d" != "$primary_domain" ]]; then
                domain_args+=("-d" "$d")
            fi
        done
    fi

    msg_info "正在通过 Cloudflare DNS-01 签发 Let's Encrypt ECDSA 真证书 (${primary_domain}${extra_domains_csv:+, $extra_domains_csv})..."
    init_tmp_dir
    local acme_log="${NW_TMP_DIR}/acme_dns01.log"
    local -a force_args=()
    [[ -d "/root/.acme.sh/${primary_domain}_ecc" ]] && force_args+=("--force")
    local acme_rc=0
    CF_Token="$cf_token" "$ACME_BIN" --issue --dns dns_cf --server letsencrypt --keylength ec-256 "${domain_args[@]}" "${force_args[@]}" >"$acme_log" 2>&1 || acme_rc=$?
    chmod 600 /root/.acme.sh/account.conf 2>/dev/null || true
    if [[ "$acme_rc" -eq 0 ]]; then
        if install_issued_cert_to_xray "$primary_domain"; then
            state_set "cert_mode" "dns_cf"
            state_set "cert_domain" "$primary_domain"
            state_set "cert_extra_domains" "$extra_domains_csv"
            msg_ok "Cloudflare DNS-01 真证书签发并部署成功！(已配置 60 天自动静默续签与 Xray 平滑重载)"
            return 0
        fi
    fi

    msg_err "Cloudflare DNS-01 证书签发失败，日志摘要如下："
    tail -n 20 "$acme_log" 2>/dev/null || true
    return 1
}

issue_cert_http01() {
    local primary_domain="$1"

    ensure_acmesh_installed "$primary_domain" || return 1

    # 检查 80 端口占用情况
    local occ80
    occ80=$(ss -tlnp 2>/dev/null | grep -E ':80[[:space:]]' | head -n1 || echo "")
    if [[ -n "$occ80" ]]; then
        msg_err "80/tcp 端口已被占用 (${occ80})，HTTP-01 standalone 验证无法启动！建议改用 [1] Cloudflare API DNS-01。"
        return 1
    fi

    # 若 UFW 激活且尚未放行 80/tcp，则仅在签发期间临时开孔，签发结束后无论成败立即关闭
    local ufw_temp_opened=false
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qw "active"; then
        if ! ufw status 2>/dev/null | grep -qE '^80(/tcp)?[[:space:]]+ALLOW'; then
            msg_info "临时放行 UFW 80/tcp 用于 HTTP-01 验证 (签发结束后自动回收)..."
            ufw allow 80/tcp comment 'NodeWizard ACME Temp' >/dev/null 2>&1 || true
            ufw_temp_opened=true
        fi
    fi

    msg_info "正在通过 HTTP-01 (80 端口) 签发 Let's Encrypt ECDSA 真证书 (${primary_domain})..."
    echo -e "${YELLOW}>> 请确保 ${primary_domain} 的 A 记录已指向 ${SERVER_IP} 且 Cloudflare 为灰云 (DNS only)。${NC}"
    init_tmp_dir
    local acme_log="${NW_TMP_DIR}/acme_http01.log"
    local -a force_args=()
    [[ -d "/root/.acme.sh/${primary_domain}_ecc" ]] && force_args+=("--force")
    local rc=0
    "$ACME_BIN" --issue --standalone --server letsencrypt --keylength ec-256 -d "$primary_domain" "${force_args[@]}" >"$acme_log" 2>&1 || rc=$?

    if [[ "$ufw_temp_opened" == "true" ]]; then
        ufw delete allow 80/tcp >/dev/null 2>&1 || true
        msg_info "已自动回收临时 UFW 80/tcp 规则。"
    fi

    if [[ "$rc" -eq 0 ]] && install_issued_cert_to_xray "$primary_domain"; then
        state_set "cert_mode" "http01"
        state_set "cert_domain" "$primary_domain"
        state_set "cert_extra_domains" ""
        msg_ok "HTTP-01 真证书签发并部署成功！"
        msg_warn "提示：HTTP-01 后续自动续签需 80/tcp 可达；若追求零 80 端口暴露与小黄云兼容，推荐使用模式 [1] Cloudflare API DNS-01。"
        return 0
    fi

    msg_err "HTTP-01 证书签发失败 (exit=${rc})，日志摘要如下："
    tail -n 20 "$acme_log" 2>/dev/null || true
    return 1
}

# 交互式签发/配置真证书向导 (可被 Hysteria2 / XHTTP 模块或 nw cert 直接调用)
setup_tls_certificate() {
    local force_reissue="${1:-false}"
    local required_domain="${2:-}"

    if [[ "$force_reissue" != "true" ]] && has_valid_tls_cert; then
        local cur_dom cur_sans cur_days
        cur_dom=$(get_cert_primary_domain)
        cur_sans=$(get_cert_san_list)
        cur_days=$(get_cert_days_left)
        if [[ -z "$required_domain" ]] || cert_covers_domain "$required_domain"; then
            echo ""
            msg_ok "检测到已有有效 TLS 真证书: ${BOLD}${GREEN}${cur_dom}${NC} (SAN: ${cur_sans:-$cur_dom} | 剩余 ${cur_days:-?} 天${required_domain:+ | 已覆盖 ${required_domain} ✅})"
            read -rp "是否直接复用现有证书？[Y/n] (默认 Y): " reuse_cert
            reuse_cert=${reuse_cert:-Y}
            if [[ "$reuse_cert" =~ ^[Yy]$ ]]; then
                ensure_cert_permissions
                return 0
            fi
        else
            echo ""
            msg_warn "现有 TLS 证书 (${cur_sans:-$cur_dom}) 尚未覆盖 ${BOLD}${CYAN}${required_domain}${NC}！"
            echo -e "${YELLOW}💡 建议直接按默认选项通过 Cloudflare API DNS-01 合并签入，让现有 Hysteria2 与新 CDN 域名共享同一张真证书。${NC}"
        fi
    fi

    # 默认优先带出已持久化的证书主域名或直连域名 (若是纯 IP 则尝试 required_domain)
    local saved_cert_dom saved_dir_dom default_dom=""
    saved_cert_dom=$(state_get "cert_domain" "")
    saved_dir_dom=$(state_get "domain_dir" "")
    if [[ -n "$saved_cert_dom" ]]; then
        default_dom="$saved_cert_dom"
    elif [[ -n "$saved_dir_dom" ]] && ! is_valid_ipv4 "$saved_dir_dom"; then
        default_dom="$saved_dir_dom"
    elif [[ -n "$required_domain" ]]; then
        default_dom="$required_domain"
    fi

    echo ""
    echo -e "${BOLD}${CYAN}🔐【ACME 真证书签发向导 (仅保留严格校验真 CA 证书模式)】${NC}"
    echo -e "  ${BOLD}[1]${NC} ${GREEN}☁️ Cloudflare API (DNS-01) [强烈推荐]${NC}"
    echo -e "      * 零 80 端口暴露 · 支持多域名 SAN / 泛域名一证通吃 · 兼容灰云直连与小黄云 CDN · 60 天永久静默续签"
    echo -e "  ${BOLD}[2]${NC} ${CYAN}🌐 HTTP-01 (80 端口临时验证) [免 Token 备用]${NC}"
    echo -e "      * 仅适用于灰云直连域名 (DNS only)，签发时临时放行 80/tcp、签完自动关闭"
    echo ""
    read -rp "请选择证书验证方式 [1-2] (默认 1): " cert_mode_opt
    cert_mode_opt=${cert_mode_opt:-1}

    local target_domain=""
    while true; do
        if [[ -n "$default_dom" ]]; then
            read -rp "请输入主证书域名 [直接回车复用: ${default_dom}]: " in_dom
            target_domain="${in_dom:-$default_dom}"
        else
            read -rp "请输入要签发证书的域名 (如 us1-dir.yourdomain.com): " target_domain
        fi
        target_domain=$(printf '%s' "$target_domain" | tr -d '[:space:]')
        if [[ -z "$target_domain" ]] || is_valid_ipv4 "$target_domain" || ! [[ "$target_domain" =~ ^(\*\.)?[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
            msg_warn "请输入合法的域名 (不能为纯 IP，如 us1-dir.yourdomain.com 或 *.yourdomain.com)。"
            continue
        fi
        break
    done

    if [[ "$cert_mode_opt" == "2" ]]; then
        if [[ "$target_domain" == \** ]]; then
            msg_warn "HTTP-01 不支持泛域名 (${target_domain})，请改用 [1] Cloudflare API DNS-01。"
            return 1
        fi
        issue_cert_http01 "$target_domain"
    else
        local prev_extra extra_csv=""
        prev_extra=$(state_get "cert_extra_domains" "")
        # 若调用方传入了需要额外覆盖的域名 (如 xxx-cdn) 且主域名未覆盖，自动合并到默认 SAN 列表
        if [[ -n "$required_domain" ]] && ! domain_matches_san_list "$required_domain" "${target_domain},${prev_extra}"; then
            prev_extra="${prev_extra:+${prev_extra},}${required_domain}"
        fi
        if [[ "$target_domain" != \** ]]; then
            echo -e "${YELLOW}💡 提示: 如本机同时启用 Hysteria2 (灰云直连) 与 VLESS-XHTTP (小黄云 CDN)，在此附带第二个域名即可一证通吃。${NC}"
            read -rp "可选：附加 SAN 域名 (逗号分隔；直接回车${prev_extra:+默认: $prev_extra}${prev_extra:-跳过}): " extra_csv
            extra_csv=$(printf '%s' "${extra_csv:-$prev_extra}" | tr -d '[:space:]')
        fi
        issue_cert_cloudflare_dns01 "$target_domain" "$extra_csv"
    fi
}

manage_cert_menu() {
    local call_mode="${1:-menu}"
    while true; do
        print_banner
        echo -e "${BOLD}${CYAN}🔐【TLS 真证书管理中心 (Let's Encrypt ECDSA + 自动续签)】${NC}\n"

        if has_valid_tls_cert; then
            local c_dom c_sans c_issuer c_days c_mode
            c_dom=$(get_cert_primary_domain)
            c_sans=$(get_cert_san_list)
            c_issuer=$(get_cert_issuer)
            c_days=$(get_cert_days_left)
            c_mode=$(state_get "cert_mode" "未知")
            echo -e "  * 证书状态     : ${BOLD}${GREEN}有效 (Active)${NC} (剩余有效期: ${BOLD}${GREEN}${c_days:-?} 天${NC})"
            echo -e "  * 主域名       : ${BOLD}${CYAN}${c_dom}${NC}"
            echo -e "  * 覆盖域名 SAN : ${c_sans:-$c_dom}"
            echo -e "  * 签发机构     : ${c_issuer} (验证模式: ${c_mode})"
            echo -e "  * 证书文件路径 : ${CERT_FULLCHAIN} (权限: root:xray 0640)"
        else
            echo -e "  * 证书状态     : ${YELLOW}尚未签发或已过期${NC}"
            echo -e "  * 说明         : 纯 VLESS-Reality 无需证书；启用 Hysteria2 / VLESS-XHTTP (TLS/CDN) 时按需签发。"
        fi
        echo ""
        echo -e "请选择操作："
        echo -e "  ${BOLD}[1]${NC} ${GREEN}🚀 签发 / 重新签发真证书 (Cloudflare DNS-01 推荐 / HTTP-01 备用)${NC}"
        echo -e "  ${BOLD}[2]${NC} ${CYAN}🔄 立即强制续签现有证书并平滑重载 Xray${NC}"
        echo -e "  ${BOLD}[3]${NC} 🔑 更新本地保存的 Cloudflare API Token"
        echo -e "  ${BOLD}[0]${NC} 返回上级菜单"
        echo "=========================================================================="
        read -rp "请输入选项编号 [0-3] (默认 1): " c_opt
        c_opt=${c_opt:-1}

        case "$c_opt" in
            1)
                setup_tls_certificate "true" || true
                [[ "$call_mode" == "cli" ]] && return 0
                read -rp "按回车键继续..." _
                ;;
            2)
                if [[ -x "$ACME_BIN" ]] && [[ -n "$(get_cert_primary_domain)" ]]; then
                    local r_dom
                    r_dom=$(get_cert_primary_domain)
                    msg_info "正在强制续签证书 (${r_dom})..."
                    if [[ -f "$CF_ENV_FILE" ]]; then
                        # shellcheck disable=SC1090
                        ( source "$CF_ENV_FILE" && export CF_Token && "$ACME_BIN" --renew -d "$r_dom" --ecc --force )
                    else
                        "$ACME_BIN" --renew -d "$r_dom" --ecc --force
                    fi
                    ensure_cert_permissions
                    systemctl reload-or-restart xray >/dev/null 2>&1 || true
                    msg_ok "续签流程执行完毕！"
                else
                    msg_warn "未检测到可续签的 acme.sh 证书记录，请先选择 [1] 签发。"
                fi
                read -rp "按回车键继续..." _
                ;;
            3)
                echo ""
                read -rsp "请输入新的 Cloudflare API Token (输入不回显，直接回车取消): " new_tok
                echo ""
                new_tok=$(printf '%s' "$new_tok" | tr -d '[:space:]')
                if [[ -n "$new_tok" ]]; then
                    mkdir -p "$STATE_DIR"
                    chmod 700 "$STATE_DIR"
                    printf 'CF_Token="%s"\n' "$new_tok" > "$CF_ENV_FILE"
                    chmod 600 "$CF_ENV_FILE"
                    msg_ok "Cloudflare API Token 已更新 (${CF_ENV_FILE}, 0600)"
                fi
                sleep 1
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
