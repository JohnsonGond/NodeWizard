# ── 4. 基础依赖、SSH 加固、UFW/Fail2ban、内核调优与老机零断连基座热补丁 ────────
install_dependencies() {
    msg_step "【Step 1/7】更新软件源并安装基础运行工具链"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq curl wget jq unzip openssl iproute2 python3 ca-certificates \
        ufw fail2ban python3-systemd procps dnsutils sudo logrotate unattended-upgrades >/dev/null 2>&1 || \
    apt-get install -y -qq curl wget jq unzip openssl iproute2 python3 ca-certificates \
        ufw fail2ban procps dnsutils sudo logrotate unattended-upgrades >/dev/null 2>&1
    apt-get install -y -qq qrencode >/dev/null 2>&1 || true

    cat <<'EOF' > /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
    systemctl enable unattended-upgrades >/dev/null 2>&1 || true
    msg_ok "基础运行环境与无人值守安全更新就绪"
}

setup_user_and_ssh() {
    msg_step "【Step 2/7】配置专用运维用户、免密 sudo 与 SSH 端口安全迁移"

    local existing_sudoers=($(detect_existing_sudoers))
    local chosen_user=""

    if [[ ${#existing_sudoers[@]} -gt 0 ]]; then
        echo -e "\n${BOLD}${CYAN}检测到系统中已存在具备 sudo 权限的非 root 用户:${NC} ${BOLD}${GREEN}${existing_sudoers[*]}${NC}"
        echo -e "  ${BOLD}[1]${NC} ${GREEN}直接复用已有用户 (推荐，直接为其配置密钥链，避免产生多余用户)${NC}"
        echo -e "  ${BOLD}[2]${NC} 新建专用运维用户"
        read -rp "请选择 [1-2] (默认 1): " user_choice
        user_choice=${user_choice:-1}

        if [[ "$user_choice" == "1" ]]; then
            if [[ ${#existing_sudoers[@]} -eq 1 ]]; then
                chosen_user="${existing_sudoers[0]}"
                msg_ok "已选定复用已有用户: ${BOLD}${GREEN}${chosen_user}${NC}"
            else
                echo "请选择要复用的具体用户:"
                local u_idx=1
                for u in "${existing_sudoers[@]}"; do
                    echo "  [$u_idx] $u"
                    u_idx=$((u_idx + 1))
                done
                read -rp "请输入编号 [1-${#existing_sudoers[@]}] (默认 1): " pick_u
                pick_u=${pick_u:-1}
                if ! [[ "$pick_u" =~ ^[0-9]+$ ]] || (( pick_u < 1 || pick_u > ${#existing_sudoers[@]} )); then
                    msg_warn "编号超出范围，自动选定第 1 个用户。"
                    pick_u=1
                fi
                local sel_idx=$((pick_u - 1))
                chosen_user="${existing_sudoers[$sel_idx]}"
                msg_ok "已选定复用已有用户: ${BOLD}${GREEN}${chosen_user}${NC}"
            fi
        fi
    fi

    if [[ -z "$chosen_user" ]]; then
        echo ""
        while true; do
            read -rp "请输入新运维用户名 [默认: ${DEFAULT_SAFE_USER}]: " input_user
            chosen_user=${input_user:-$DEFAULT_SAFE_USER}
            if [[ "$chosen_user" == "root" ]] || ! [[ "$chosen_user" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
                msg_warn "用户名 '${chosen_user}' 不合法 (须为小写字母/下划线开头，仅含小写字母/数字/_/-，且不能为 root)，请重新输入。"
                continue
            fi
            break
        done

        if ! id -u "$chosen_user" >/dev/null 2>&1; then
            msg_info "正在创建专用运维用户: ${chosen_user} ..."
            useradd -m -s /bin/bash "$chosen_user"
        fi
        usermod -aG sudo "$chosen_user" >/dev/null 2>&1 || true
        msg_ok "用户 ${chosen_user} 创建就绪"
    fi

    MAINT_USER="$chosen_user"

    init_tmp_dir
    local tmp_sudoers="${NW_TMP_DIR}/99-${MAINT_USER}"
    printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$MAINT_USER" > "$tmp_sudoers"
    chmod 0440 "$tmp_sudoers"
    if command -v visudo >/dev/null 2>&1; then
        if visudo -cf "$tmp_sudoers" >/dev/null 2>&1; then
            mv -f "$tmp_sudoers" "/etc/sudoers.d/99-${MAINT_USER}"
            chmod 0440 "/etc/sudoers.d/99-${MAINT_USER}"
        else
            rm -f "$tmp_sudoers"
            msg_err "sudoers 语法校验未通过，跳过写入 /etc/sudoers.d/99-${MAINT_USER}！"
        fi
    else
        mv -f "$tmp_sudoers" "/etc/sudoers.d/99-${MAINT_USER}"
        chmod 0440 "/etc/sudoers.d/99-${MAINT_USER}"
    fi

    local user_home
    user_home=$(getent passwd "$MAINT_USER" | cut -d: -f6)
    [[ -z "$user_home" ]] && user_home="/home/${MAINT_USER}"
    local user_ssh_dir="${user_home}/.ssh"
    mkdir -p "$user_ssh_dir" /root/.ssh
    chmod 700 "$user_ssh_dir" /root/.ssh
    touch "${user_ssh_dir}/authorized_keys"

    local existing_valid_keys="" existing_key_count=0 default_key_mode="1"
    if [[ -s "${user_ssh_dir}/authorized_keys" ]]; then
        existing_valid_keys=$(validate_ssh_pubkey "$(cat "${user_ssh_dir}/authorized_keys")" || true)
        if [[ -n "$existing_valid_keys" ]]; then
            existing_key_count=$(printf '%s\n' "$existing_valid_keys" | wc -l | tr -d '[:space:]')
            default_key_mode="0"
        fi
    fi

    echo ""
    msg_info "正在配置 ${MAINT_USER} 的 SSH Authorized Keys 认证密钥..."
    echo -e "请选择 SSH 身份认证密钥配置方式："
    if [[ "$existing_key_count" -gt 0 ]]; then
        echo -e "  ${BOLD}[0]${NC} ${GREEN}✅ 保持现有公钥不变 (当前已检测到 ${existing_key_count} 条有效公钥，默认)${NC}"
    fi
    echo -e "  ${BOLD}[1]${NC} ${GREEN}🚀 在线同步 Termius 专属密钥链 (通过 sshid.io 动态拉取公钥)${NC}"
    echo -e "  ${BOLD}[2]${NC} ${CYAN}🔑 现场为本节点生成全新独立 ED25519 密钥对 (即时输出私钥供本地保存)${NC}"
    echo -e "  ${BOLD}[3]${NC} ✍️ 手动粘贴公钥字符串"
    read -rp "请选择 [${default_key_mode}-3] (默认 ${default_key_mode}): " key_mode_choice
    key_mode_choice=${key_mode_choice:-$default_key_mode}

    case "$key_mode_choice" in
        0)
            if [[ "$existing_key_count" -gt 0 ]]; then
                msg_ok "保持 ${MAINT_USER} 现有的 ${existing_key_count} 条有效 SSH 公钥不变"
            else
                msg_warn "未检测到有效现有公钥，稍后将触发应急密钥保护。"
            fi
            ;;
        2)
            msg_info "正在生成全新高安全 ED25519 密钥对..."
            local tmp_key="${NW_TMP_DIR}/nodewizard_ed25519_${MAINT_USER}"
            rm -f "${tmp_key}" "${tmp_key}.pub"
            ssh-keygen -t ed25519 -N "" -f "$tmp_key" -C "${MAINT_USER}@${SERVER_IP}-$(date +%Y%m%d)" >/dev/null 2>&1
            cat "${tmp_key}.pub" >> "${user_ssh_dir}/authorized_keys"

            echo ""
            echo "=========================================================================="
            echo -e "  ${BOLD}${YELLOW}⚠️  【重要凭证】新节点专属 ED25519 私钥已生成，请立即完整复制保存！${NC}"
            echo -e "  ${RED}关闭或断开此窗口后，服务器将不再保存此私钥！请直接导入 Termius 或本地私钥文件。${NC}"
            echo "=========================================================================="
            echo -e "${CYAN}${BOLD}"
            cat "$tmp_key"
            echo -e "${NC}"
            echo "=========================================================================="
            read -rp "请确认已将上述私钥完整复制并妥善保存好，按回车键继续后续加固流程..." _

            shred -u "$tmp_key" 2>/dev/null || rm -f "$tmp_key"
            rm -f "${tmp_key}.pub"
            msg_ok "新节点专属 ED25519 密钥对配置就绪 (私钥已安全擦除)"
            ;;
        3)
            echo ""
            local attempt=0 pasted_key="" valid_pasted=""
            while (( attempt < 3 )); do
                read -rp "请粘贴您的公钥内容 (形如 ssh-ed25519 AAAA... 或 ssh-rsa AAAA...，直接回车跳过): " pasted_key
                [[ -z "$pasted_key" ]] && break
                if valid_pasted=$(validate_ssh_pubkey "$pasted_key"); then
                    printf '%s\n' "$valid_pasted" >> "${user_ssh_dir}/authorized_keys"
                    msg_ok "自定义公钥已通过格式校验并追加"
                    break
                else
                    attempt=$((attempt + 1))
                    msg_warn "输入的公钥格式无效 (请确保是完整公钥而非私钥或截断文本，剩余重试次数: $((3 - attempt)))"
                fi
            done
            ;;
        *)
            echo ""
            msg_info "Termius 用户公钥在线同步服务 (由 sshid.io 提供)"
            local sshid_username=""
            read -rp "请输入您的 Termius / sshid 用户名 (直接回车跳过): " sshid_username
            if [[ -n "$sshid_username" ]]; then
                msg_info "正在向 https://sshid.io/${sshid_username} 在线同步最新公钥链..."
                local fetched_keys="" valid_fetched=""
                fetched_keys=$(curl -fsSL --max-time 8 "https://sshid.io/${sshid_username}" 2>/dev/null || curl -fsSL --max-time 8 "https://sshid.io/${sshid_username}/ED25519" 2>/dev/null || echo "")

                if [[ -n "$fetched_keys" ]] && valid_fetched=$(validate_ssh_pubkey "$fetched_keys"); then
                    printf '%s\n' "$valid_fetched" >> "${user_ssh_dir}/authorized_keys"
                    local fetched_cnt
                    fetched_cnt=$(printf '%s\n' "$valid_fetched" | wc -l | tr -d '[:space:]')
                    msg_ok "成功从 sshid.io/@${sshid_username} 同步并校验通过 ${fetched_cnt} 条 SSH 公钥！"
                else
                    msg_warn "未能从 https://sshid.io/${sshid_username} 拉取到有效公钥，请核实用户名或网络连接。"
                fi
            fi
            ;;
    esac

    echo ""
    read -rp "是否需要追加一条自定义备用公钥作为双保险？[y/N] (默认 N): " add_backup_key
    if [[ "$add_backup_key" =~ ^[Yy]$ ]]; then
        read -rp "请粘贴备用公钥: " extra_key
        local valid_extra=""
        if [[ -n "$extra_key" ]] && valid_extra=$(validate_ssh_pubkey "$extra_key"); then
            printf '%s\n' "$valid_extra" >> "${user_ssh_dir}/authorized_keys"
            msg_ok "备用公钥已通过格式校验并追加"
        elif [[ -n "$extra_key" ]]; then
            msg_warn "备用公钥格式无效，已忽略以免破坏 authorized_keys。"
        fi
    fi

    local final_valid_keys=""
    if [[ -s "${user_ssh_dir}/authorized_keys" ]]; then
        final_valid_keys=$(validate_ssh_pubkey "$(cat "${user_ssh_dir}/authorized_keys")" || true)
    fi

    if [[ -z "$final_valid_keys" ]]; then
        echo ""
        msg_warn "检测到当前未配置任何有效的 SSH 公钥！为防止关闭密码登录后失联，现为您自动生成紧急恢复 ED25519 密钥对..."
        local emergency_key="${NW_TMP_DIR}/nodewizard_emergency_${MAINT_USER}"
        rm -f "${emergency_key}" "${emergency_key}.pub"
        ssh-keygen -t ed25519 -N "" -f "$emergency_key" -C "emergency-${MAINT_USER}@${SERVER_IP}" >/dev/null 2>&1
        final_valid_keys=$(cat "${emergency_key}.pub")

        echo "=========================================================================="
        echo -e "  ${BOLD}${RED}⚠️  【紧急恢复私钥】请务必立即复制并保存以下私钥，否则您将无法登录服务器！${NC}"
        echo "=========================================================================="
        echo -e "${YELLOW}${BOLD}"
        cat "$emergency_key"
        echo -e "${NC}"
        echo "=========================================================================="
        read -rp "确认已复制此紧急私钥后，按回车键继续..." _
        shred -u "$emergency_key" 2>/dev/null || rm -f "$emergency_key"
        rm -f "${emergency_key}.pub"
        msg_ok "紧急 ED25519 公钥已注入"
    fi

    printf '%s\n' "$final_valid_keys" | sort -u > "${user_ssh_dir}/authorized_keys"
    chmod 600 "${user_ssh_dir}/authorized_keys"
    chown -R "${MAINT_USER}:${MAINT_USER}" "$user_ssh_dir"

    touch /root/.ssh/authorized_keys
    cat "${user_ssh_dir}/authorized_keys" >> /root/.ssh/authorized_keys
    sort -u /root/.ssh/authorized_keys -o /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys
    msg_ok "公钥凭据链注入完毕 (已校验并安全合并至 ${MAINT_USER} 与 root)"

    if systemctl is-active ssh.socket >/dev/null 2>&1 || systemctl is-enabled ssh.socket >/dev/null 2>&1; then
        systemctl disable --now ssh.socket >/dev/null 2>&1 || true
        systemctl enable --now ssh.service >/dev/null 2>&1 || true
    fi

    OLD_SSH_PORT=$(get_current_ssh_port)
    local need_change_port=false

    echo ""
    if [[ "$OLD_SSH_PORT" -gt 30000 && "$OLD_SSH_PORT" -le 65535 ]]; then
        echo -e "${BOLD}${GREEN}[ OK ] 检测到当前 SSH 监听端口为: ${OLD_SSH_PORT} [已是安全高位端口 (>30000)]${NC}"
        read -rp "是否保持现有端口 (${OLD_SSH_PORT})？[Y/n] (默认 Y，不改动避免 Termius 标签失效): " keep_port_choice
        keep_port_choice=${keep_port_choice:-Y}
        if [[ ! "$keep_port_choice" =~ ^[Yy]$ ]]; then
            need_change_port=true
        else
            TARGET_SSH_PORT=$OLD_SSH_PORT
            msg_ok "保持当前安全 SSH 端口: ${TARGET_SSH_PORT}"
        fi
    else
        echo -e "${BOLD}${YELLOW}[WARN] 检测到当前 SSH 监听端口为: ${OLD_SSH_PORT} [非安全高位端口 (<=30000)，易遭扫描爆破]${NC}"
        need_change_port=true
    fi

    if [[ "$need_change_port" == "true" ]]; then
        local recommended_port
        recommended_port=$(get_random_high_port)
        echo -e "系统已为您计算推荐可用随机高位安全端口: ${BOLD}${GREEN}${recommended_port}${NC}"
        read -rp "请输入新 SSH 端口 [直接回车默认使用随机高位 ${recommended_port}，或输入自定义端口]: " input_ssh_port
        TARGET_SSH_PORT=${input_ssh_port:-$recommended_port}

        if ! [[ "$TARGET_SSH_PORT" =~ ^[0-9]+$ ]] || [[ "$TARGET_SSH_PORT" -lt 1024 ]] || [[ "$TARGET_SSH_PORT" -gt 65535 ]]; then
            msg_warn "输入端口不合法，自动回退采用推荐端口: ${recommended_port}"
            TARGET_SSH_PORT=$recommended_port
        fi
    fi

    msg_info "应用高安全级别 SSH 策略 (端口: ${TARGET_SSH_PORT}, 仅密钥登录, 禁用密码与 Root)..."
    local ssh_conf="/etc/ssh/sshd_config"
    local ssh_dropin_dir="/etc/ssh/sshd_config.d"
    local ssh_dropin="${ssh_dropin_dir}/00-nodewizard.conf"
    local ssh_bak="${ssh_conf}.bak_$(date +%Y%m%d%H%M%S)"
    cp "$ssh_conf" "$ssh_bak"
    chmod 600 "$ssh_bak" 2>/dev/null || true

    mkdir -p "$ssh_dropin_dir"
    cat <<EOF > "$ssh_dropin"
# Managed by NodeWizard (${NW_VERSION})
Port ${TARGET_SSH_PORT}
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
EOF
    chmod 644 "$ssh_dropin"

    if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$ssh_conf" 2>/dev/null; then
        local tmp_sshd="${NW_TMP_DIR}/sshd_config.tmp"
        { echo "Include /etc/ssh/sshd_config.d/*.conf"; cat "$ssh_conf"; } > "$tmp_sshd"
        cat "$tmp_sshd" > "$ssh_conf"
    fi

    sed -i -E "s/^[# ]*Port[[:space:]]+[0-9]+/Port ${TARGET_SSH_PORT}/" "$ssh_conf"
    sed -i -E 's/^[# ]*PermitRootLogin[[:space:]]+.*/PermitRootLogin no/' "$ssh_conf"
    sed -i -E 's/^[# ]*PasswordAuthentication[[:space:]]+.*/PasswordAuthentication no/' "$ssh_conf"
    sed -i -E 's/^[# ]*PubkeyAuthentication[[:space:]]+.*/PubkeyAuthentication yes/' "$ssh_conf"
    sed -i -E 's/^[# ]*KbdInteractiveAuthentication[[:space:]]+.*/KbdInteractiveAuthentication no/' "$ssh_conf"

    for subconf in "${ssh_dropin_dir}"/*.conf; do
        [[ -f "$subconf" && "$subconf" != "$ssh_dropin" ]] || continue
        sed -i -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]+yes/PasswordAuthentication no/I' "$subconf"
        sed -i -E 's/^[[:space:]]*PermitRootLogin[[:space:]]+.*/PermitRootLogin no/I' "$subconf"
        sed -i -E 's/^[[:space:]]*KbdInteractiveAuthentication[[:space:]]+yes/KbdInteractiveAuthentication no/I' "$subconf"
        sed -i -E 's/^[[:space:]]*ChallengeResponseAuthentication[[:space:]]+yes/ChallengeResponseAuthentication no/I' "$subconf"
        sed -i -E 's/^[[:space:]]*Port[[:space:]]+[0-9]+/# Port overridden by 00-nodewizard.conf/I' "$subconf"
    done

    if command -v ufw >/dev/null 2>&1; then
        ufw allow "${TARGET_SSH_PORT}/tcp" comment 'SSH Port' >/dev/null 2>&1 || true
    fi

    if sshd -t 2>/dev/null; then
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
        msg_ok "SSH 服务已在端口生效: ${BOLD}${GREEN}${TARGET_SSH_PORT}${NC} (运维用户: ${MAINT_USER})"
    else
        cp -f "$ssh_bak" "$ssh_conf"
        rm -f "$ssh_dropin"
        msg_err "sshd 配置校验未通过！已自动回滚原有配置 (${ssh_bak})，请检查 ${ssh_conf}。"
    fi
}

setup_firewall_and_security() {
    local include_proxy_port="${1:-true}"
    msg_step "【Step 3/7】配置 UFW 极简白名单防火墙与 Fail2ban 自动防御"

    if [[ -n "${OLD_SSH_PORT:-}" && "$OLD_SSH_PORT" != "$TARGET_SSH_PORT" ]]; then
        msg_info "检测到 SSH 端口由 ${OLD_SSH_PORT} 变更为 ${TARGET_SSH_PORT}，正在清理 UFW 中旧端口规则..."
        ufw delete allow "${OLD_SSH_PORT}/tcp" >/dev/null 2>&1 || true
    fi

    local proxy_port
    proxy_port=$(state_get "xray_port" "443")
    if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        local cfg_p
        cfg_p=$(jq -r '.inbounds[0].port // empty' /usr/local/etc/xray/config.json 2>/dev/null || echo "")
        [[ "$cfg_p" =~ ^[0-9]+$ ]] && proxy_port="$cfg_p"
    fi

    ufw default deny incoming >/dev/null 2>&1
    ufw default allow outgoing >/dev/null 2>&1
    ufw allow "${TARGET_SSH_PORT}/tcp" comment 'SSH Port' >/dev/null 2>&1
    if [[ "$include_proxy_port" == "true" || -f /usr/local/etc/xray/config.json ]]; then
        msg_info "配置 UFW 极简入站白名单 (默认阻断，精准放行: ${TARGET_SSH_PORT}/tcp, ${proxy_port}/tcp)..."
        ufw allow "${proxy_port}/tcp" comment 'Xray Reality Port' >/dev/null 2>&1
    else
        msg_info "配置 UFW 极简入站白名单 (默认阻断，精准放行: ${TARGET_SSH_PORT}/tcp)..."
    fi
    ufw --force enable >/dev/null 2>&1
    msg_ok "UFW 防火墙启用就绪"

    local f2b_banaction="ufw"
    if ! command -v ufw >/dev/null 2>&1; then
        if command -v nft >/dev/null 2>&1; then
            f2b_banaction="nftables-multiport"
        else
            f2b_banaction="iptables-multiport"
        fi
    fi

    msg_info "配置 Fail2ban 联动防御 (监控端口: ${TARGET_SSH_PORT}, 动作: ${f2b_banaction}, 3 次失败封禁 24 小时)..."
    cat <<EOF > /etc/fail2ban/jail.local
[DEFAULT]
bantime   = 86400
findtime  = 600
maxretry  = 3
backend   = systemd
banaction = ${f2b_banaction}

[sshd]
enabled   = true
port      = ${TARGET_SSH_PORT}
logpath   = %(sshd_log)s
EOF
    systemctl enable fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true
    if systemctl is-active --quiet fail2ban; then
        msg_ok "Fail2ban 暴力破解守护已激活 (backend=systemd / banaction=${f2b_banaction})"
    else
        msg_warn "Fail2ban 启动失败！请执行 journalctl -u fail2ban -n 15 排查 (常见原因为缺少 python3-systemd)。"
    fi
}

setup_system_base_and_tcpfit() {
    msg_step "【Step 4/7】配置系统 BBR 原生保底、DNS、Swap、日志限额并预装 tcpfit"

    ensure_hosts_entry "true"

    local total_swap_kb
    total_swap_kb=$(grep SwapTotal /proc/meminfo | awk '{print $2}')
    if [[ "$total_swap_kb" -lt 524288 ]]; then
        msg_info "正在创建 1GB /swapfile 虚拟内存防小内存 OOM..."
        local root_fstype
        root_fstype=$(stat -f -c %T / 2>/dev/null || echo "")
        if [[ "$root_fstype" == "btrfs" ]]; then
            truncate -s 0 /swapfile 2>/dev/null || true
            chattr +C /swapfile 2>/dev/null || true
            dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
        else
            fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
        fi
        chmod 600 /swapfile
        if mkswap /swapfile >/dev/null 2>&1 && swapon /swapfile >/dev/null 2>&1; then
            if ! grep -q '^/swapfile[[:space:]]' /etc/fstab; then
                echo '/swapfile none swap sw 0 0' >> /etc/fstab
            fi
            msg_ok "1GB Swapfile 创建并激活成功"
        else
            rm -f /swapfile 2>/dev/null || true
            msg_warn "当前环境不支持挂载 /swapfile (可能为 LXC/OpenVZ 容器或权限受限)，已清理临时文件并安全跳过。"
        fi
    else
        msg_ok "系统已有足够 Swap (${total_swap_kb} kB)"
    fi

    msg_info "启用内核原生 BBR + FQ 拥塞控制基线、网络防泛洪加固并锁定禁用 MPTCP..."
    modprobe tcp_bbr 2>/dev/null || true
    modprobe sch_fq 2>/dev/null || true
    cat <<EOF > /etc/sysctl.d/99-bbr-baseline.conf
vm.swappiness = 10
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
fs.file-max = 1048576
net.core.somaxconn = 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.mptcp.enabled = 0
EOF
    sysctl --system >/dev/null 2>&1 || true
    msg_ok "内核原生 BBR + FQ 基础调优与 MPTCP 漏洞封堵已生效"

    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        msg_info "检测到 systemd-resolved 活跃，配置系统 DNS 至 Google/Cloudflare (8.8.8.8 / 8.8.4.4)..."
        mkdir -p /etc/systemd/resolved.conf.d
        cat <<EOF > /etc/systemd/resolved.conf.d/dns.conf
[Resolve]
DNS=8.8.8.8 8.8.4.4
FallbackDNS=1.1.1.1 1.0.0.1
EOF
        systemctl restart systemd-resolved >/dev/null 2>&1 || true
        msg_ok "systemd-resolved 上游 DNS 配置已生效"
    else
        local cur_ns
        cur_ns=$(grep -E '^nameserver ' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | tr '\n' ' ' || echo "未知")
        msg_info "当前系统未启用 systemd-resolved (沿用 /etc/resolv.conf: ${cur_ns})；Xray 代理流量仍独立走加密 DoH。"
    fi

    mkdir -p /etc/systemd/journald.conf.d
    cat <<EOF > /etc/systemd/journald.conf.d/size-limit.conf
[Journal]
SystemMaxUse=100M
RuntimeMaxUse=50M
EOF
    systemctl restart systemd-journald >/dev/null 2>&1 || true
    msg_ok "systemd-journald 日志硬顶配额 (100MB) 生效"

    msg_info "预装社区专业调优工具 tcpfit 至 /usr/local/bin/tcpfit ..."
    if curl -fsSL --max-time 10 https://raw.githubusercontent.com/Kylin010/tcpfit/main/tcpfit.sh -o /usr/local/bin/tcpfit 2>/dev/null; then
        chmod +x /usr/local/bin/tcpfit 2>/dev/null || true
        msg_ok "tcpfit 预装完毕 (可随时在终端输入 ${BOLD}tcpfit${NC} 运行)"
    else
        msg_warn "tcpfit 下载超时，已跳过 (不影响主体部署，后续可通过 nw upgrade 补装)。"
    fi
}

# 老 VPS 零断连系统基座热补丁引擎 (幂等、无交互、绝对不改 SSH 端口/用户/公钥)
apply_base_patches() {
    local call_mode="${1:-inline}"
    if [[ "$call_mode" != "inline" ]]; then
        print_banner
        msg_step "【系统基座热补丁】正在为老节点同步最新安全基线 (零 SSH 断连风险)..."
    else
        msg_info "正在同步老节点系统基座热补丁 (自动安全更新 / Fail2ban / 内核防泛洪 / 旧备份权限)..."
    fi

    local patched_items=()

    # 1. /etc/hosts 本机映射校验
    ensure_hosts_entry "false"

    # 2. 激活 unattended-upgrades 无人值守安全更新
    if dpkg -s unattended-upgrades >/dev/null 2>&1; then
        if [[ ! -f /etc/apt/apt.conf.d/20auto-upgrades ]] || ! grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null; then
            cat <<'EOF' > /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
            systemctl enable unattended-upgrades >/dev/null 2>&1 || true
            patched_items+=("激活 unattended-upgrades")
        fi
    fi

    # 3. 内核防泛洪/防重定向 + MPTCP 封堵增量补全 (保留已有调优项)
    local bbr_conf="/etc/sysctl.d/99-bbr-baseline.conf"
    touch "$bbr_conf"
    local sysctl_changed=false
    local kv k
    for kv in \
        "net.ipv4.tcp_syncookies = 1" \
        "net.ipv4.conf.all.accept_redirects = 0" \
        "net.ipv4.conf.default.accept_redirects = 0" \
        "net.mptcp.enabled = 0"; do
        k="${kv%% *}"
        if ! grep -qE "^[[:space:]]*${k//./\\.}[[:space:]]*=" "$bbr_conf" 2>/dev/null; then
            echo "$kv" >> "$bbr_conf"
            sysctl_changed=true
        fi
    done
    if [[ "$sysctl_changed" == "true" ]]; then
        sysctl --system >/dev/null 2>&1 || true
        patched_items+=("内核防泛洪/MPTCP sysctl 补全")
    fi

    # 4. 修复老节点 Fail2ban 缺失 banaction=ufw 或 python3-systemd 导致的静默失效
    if command -v fail2ban-server >/dev/null 2>&1 && [[ -f /etc/fail2ban/jail.local ]]; then
        local f2b_changed=false
        if ! grep -qE '^[[:space:]]*banaction[[:space:]]*=' /etc/fail2ban/jail.local 2>/dev/null; then
            local f2b_act="ufw"
            if ! (command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qw "active"); then
                if command -v nft >/dev/null 2>&1; then
                    f2b_act="nftables-multiport"
                else
                    f2b_act="iptables-multiport"
                fi
            fi
            sed -i "/^\[DEFAULT\]/a banaction = ${f2b_act}" /etc/fail2ban/jail.local 2>/dev/null || true
            f2b_changed=true
        fi
        if [[ "$f2b_changed" == "true" ]] || ! systemctl is-active --quiet fail2ban 2>/dev/null; then
            systemctl enable fail2ban >/dev/null 2>&1 || true
            systemctl restart fail2ban >/dev/null 2>&1 || true
            if systemctl is-active --quiet fail2ban 2>/dev/null; then
                patched_items+=("Fail2ban banaction 联动修复并激活")
            else
                msg_warn "Fail2ban 重启后仍未激活，请检查 journalctl -u fail2ban -n 10"
            fi
        fi
    fi

    # 5. 安全收敛老节点遗留的历史 Xray 配置备份权限 (0640) 并仅保留最近 5 份
    if ls /usr/local/etc/xray/config.json.bak_* >/dev/null 2>&1; then
        local baks_fixed=false
        local bf
        for bf in /usr/local/etc/xray/config.json.bak_*; do
            [[ -f "$bf" ]] || continue
            local bperm
            bperm=$(stat -c '%a' "$bf" 2>/dev/null || echo "644")
            if [[ "$bperm" != "640" && "$bperm" != "600" ]]; then
                chown root:xray "$bf" 2>/dev/null || true
                chmod 640 "$bf" 2>/dev/null || true
                baks_fixed=true
            fi
        done
        local old_bak_count
        old_bak_count=$(ls -1t /usr/local/etc/xray/config.json.bak_* 2>/dev/null | tail -n +6 | wc -l | tr -d '[:space:]')
        if [[ "${old_bak_count:-0}" -gt 0 ]]; then
            ls -1t /usr/local/etc/xray/config.json.bak_* 2>/dev/null | tail -n +6 | xargs -r rm -f 2>/dev/null || true
            baks_fixed=true
        fi
        [[ "$baks_fixed" == "true" ]] && patched_items+=("历史配置备份权限收敛(0640)与清理")
    fi

    # 6. 若当前 SSH 已处于加固状态但尚未落盘 00-nodewizard.conf，按当前生效端口无损补写兜底
    if [[ -d /etc/ssh/sshd_config.d && ! -f /etc/ssh/sshd_config.d/00-nodewizard.conf ]]; then
        local eff_root eff_pwd eff_port
        eff_root=$(get_effective_sshd_opt "permitrootlogin")
        eff_pwd=$(get_effective_sshd_opt "passwordauthentication")
        eff_port=$(get_current_ssh_port)
        if [[ "$eff_root" == "no" && "$eff_pwd" == "no" && "$eff_port" =~ ^[0-9]+$ ]]; then
            cat <<EOF > /etc/ssh/sshd_config.d/00-nodewizard.conf
# Managed by NodeWizard (${NW_VERSION}) - synced without changing port/keys
Port ${eff_port}
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
EOF
            chmod 644 /etc/ssh/sshd_config.d/00-nodewizard.conf
            if sshd -t 2>/dev/null; then
                patched_items+=("SSH 00-nodewizard.conf 同端口兜底同步")
            else
                rm -f /etc/ssh/sshd_config.d/00-nodewizard.conf
            fi
        fi
    fi

    # 7. 自动回填缺失的 state.json 基线字段 (端口 / Access Log)
    if [[ -f /usr/local/etc/xray/config.json ]] && command -v jq >/dev/null 2>&1; then
        if [[ -z "$(state_get xray_port "")" ]]; then
            local cur_xp
            cur_xp=$(jq -r '.inbounds[0].port // 443' /usr/local/etc/xray/config.json 2>/dev/null || echo "443")
            state_set "xray_port" "$cur_xp"
        fi
        if [[ -z "$(state_get access_log "")" ]]; then
            local cur_al
            cur_al=$(jq -r '.log.access // "none"' /usr/local/etc/xray/config.json 2>/dev/null || echo "on")
            if [[ "$cur_al" == "none" ]]; then
                state_set "access_log" "none"
            else
                state_set "access_log" "on"
            fi
        fi
    fi

    if [[ ${#patched_items[@]} -gt 0 ]]; then
        msg_ok "基座热补丁已应用 (${#patched_items[@]} 项): ${patched_items[*]}"
    else
        msg_ok "系统基座已是最新安全基线，无需额外修补。"
    fi

    if [[ "$call_mode" == "menu" ]]; then
        read -rp "按回车键返回..." _
    fi
}
