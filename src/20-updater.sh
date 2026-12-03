# ── 1. 终端横幅、版本检测、Xray 双轨安装与 SHA256 校验自更新 ─────────────────
print_banner() {
    [[ -t 1 && "${TERM:-dumb}" != "dumb" && "${TERM:-unknown}" != "unknown" ]] && clear 2>/dev/null || true
    echo -e "${CYAN}${BOLD}"
    cat <<'BANNER'
  _   _           _     __        ___                  _ 
 | \ | | ___   __| | ___\ \      / (_)______ _ _ __ __| |
 |  \| |/ _ \ / _` |/ _ \\ \ /\ / /| |_  / _` | '__/ _` |
 | |\  | (_) | (_| |  __/ \ V  V / | |/ / (_| | | | (_| |
 |_| \_|\___/ \__,_|\___|  \_/\_/  |_/___|\__,_|_|  \__,_|
BANNER
    echo -e "${NC}"
    echo -e "  ${BOLD}${MAGENTA}🧙‍♂️ Cloud Infrastructure Node Provisioning Wizard (NodeWizard ${GREEN}${NW_VERSION}${MAGENTA})${NC}"
    echo -e "  ${CYAN}工业级基座加固 · 老机无损热补丁 · Xray+WARP 深度路由 · 快捷命令: ${BOLD}${GREEN}nw${NC}${CYAN} / ${BOLD}${GREEN}nodewiz${NC}"
    echo "=========================================================================="
    echo ""
}

get_remote_version() {
    local r_ver=""
    r_ver=$(curl -fsSL --max-time 4 "$SCRIPT_URL" 2>/dev/null | grep -m1 '^NW_VERSION=' | cut -d'"' -f2 || true)
    if [[ -z "$r_ver" ]]; then
        r_ver=$(curl -fsSL --max-time 3 "$SHORT_URL" 2>/dev/null | grep -m1 '^NW_VERSION=' | cut -d'"' -f2 || true)
    fi
    echo "${r_ver:-未知}"
}

get_installed_xray_ver() {
    if command -v xray >/dev/null 2>&1; then
        xray version 2>/dev/null | awk 'NR==1{print $2}' | sed 's/^v//'
    else
        echo ""
    fi
}

# 判定当前已安装的 Xray 是否强制要求后量子密钥 (X25519MLKEM768, 自 v26.9.8 起强制)
is_xray_pqc_enforced() {
    local ver
    ver=$(get_installed_xray_ver)
    if [[ -z "$ver" ]]; then
        [[ "${XRAY_CORE_TRACK:-}" == "classic" ]] && return 1
        return 0
    fi
    local major minor patch
    major=$(echo "$ver" | cut -d'.' -f1)
    minor=$(echo "$ver" | cut -d'.' -f2)
    patch=$(echo "$ver" | cut -d'.' -f3 | sed 's/[^0-9].*//')
    patch=${patch:-0}
    if [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ && "$patch" =~ ^[0-9]+$ ]]; then
        if (( major > 26 || (major == 26 && minor > 9) || (major == 26 && minor == 9 && patch >= 8) )); then
            return 0
        else
            return 1
        fi
    fi
    return 0
}

# 内核层禁用 MPTCP (封堵 Linux 内核 MPTCP 提权漏洞，提升安全基线)
ensure_kernel_mptcp_disabled() {
    if [[ -f /etc/sysctl.d/99-bbr-baseline.conf ]] && ! grep -q '^net\.mptcp\.enabled' /etc/sysctl.d/99-bbr-baseline.conf 2>/dev/null; then
        echo "net.mptcp.enabled = 0" >> /etc/sysctl.d/99-bbr-baseline.conf
    elif [[ ! -f /etc/sysctl.d/99-bbr-baseline.conf ]]; then
        echo "net.mptcp.enabled = 0" > /etc/sysctl.d/99-bbr-baseline.conf
    fi
    sysctl -w net.mptcp.enabled=0 >/dev/null 2>&1 || true
}

install_xray_core_by_track() {
    local track="${1:-classic}"
    if ! command -v unzip >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq >/dev/null 2>&1 || true
        apt-get install -y -qq unzip >/dev/null 2>&1 || true
    fi
    ensure_kernel_mptcp_disabled
    init_tmp_dir
    local install_log="${NW_TMP_DIR}/xray_install.log"
    local installer_script="${NW_TMP_DIR}/xray_install_release.sh"

    if ! curl -fsSL --max-time 20 "https://github.com/XTLS/Xray-install/raw/main/install-release.sh" -o "$installer_script" 2>"$install_log"; then
        msg_err "无法下载 Xray 官方安装脚本，请检查 GitHub 网络连通性。"
        [[ -s "$install_log" ]] && tail -n 5 "$install_log"
        return 1
    fi

    local rc=0
    if [[ "$track" == "classic" ]]; then
        msg_info "正在部署 Xray-core 【中转稳连经典版 ${XRAY_CLASSIC_VER}】(单包 X25519 握手，防跨境分片丢包)..."
        bash "$installer_script" install --version "${XRAY_CLASSIC_VER}" >"$install_log" 2>&1 || rc=$?
    else
        msg_info "正在部署 Xray-core 【最新后量子加密版 latest】(强制 X25519MLKEM768)..."
        bash "$installer_script" install >"$install_log" 2>&1 || rc=$?
    fi

    if [[ "$rc" -ne 0 ]] || ! command -v xray >/dev/null 2>&1; then
        msg_err "Xray-core 安装/切换失败 (exit=${rc})，错误日志摘要如下："
        tail -n 15 "$install_log" 2>/dev/null || true
        return 1
    fi

    bash "$installer_script" install-geodata >/dev/null 2>&1 || msg_warn "GeoIP/GeoSite 规则库同步受阻，将保留已有规则库。"
    return 0
}

# 校验下载脚本的 SHA256 完整性 (若远端存在 .sha256 则强校验，不匹配直接拒绝)
verify_script_sha256() {
    local script_file="$1"
    command -v sha256sum >/dev/null 2>&1 || return 0
    local remote_sha_line expected_sha actual_sha
    remote_sha_line=$(curl -fsSL --max-time 8 "$SCRIPT_SHA256_URL" 2>/dev/null || echo "")
    expected_sha=$(echo "$remote_sha_line" | awk '{print $1}')
    if [[ -z "$expected_sha" || ! "$expected_sha" =~ ^[a-fA-F0-9]{64}$ ]]; then
        return 2 # 远端暂未提供有效 .sha256 (向后兼容旧版)
    fi
    actual_sha=$(sha256sum "$script_file" | awk '{print $1}')
    if [[ "${actual_sha,,}" == "${expected_sha,,}" ]]; then
        return 0
    fi
    return 1
}

ensure_shortcut_installed() {
    if [[ -f "$0" && "$0" != "$INSTALL_PATH" && "$0" != "$ALIAS_PATH" ]] && grep -q "NodeWizard" "$0" 2>/dev/null; then
        cp -f "$0" "$INSTALL_PATH" 2>/dev/null || true
        chmod +x "$INSTALL_PATH" 2>/dev/null || true
        ln -sf "$INSTALL_PATH" "$ALIAS_PATH" 2>/dev/null || true
    elif [[ ! -f "$INSTALL_PATH" ]]; then
        if command -v curl >/dev/null 2>&1; then
            init_tmp_dir
            local tmp_dl="${NW_TMP_DIR}/nodewizard_init.sh"
            if curl -fsSL --max-time 10 "$SCRIPT_URL" -o "$tmp_dl" 2>/dev/null || curl -fsSL --max-time 10 "$SHORT_URL" -o "$tmp_dl" 2>/dev/null; then
                if bash -n "$tmp_dl" 2>/dev/null && grep -q "NodeWizard" "$tmp_dl" 2>/dev/null; then
                    local sha_rc=0
                    verify_script_sha256 "$tmp_dl" || sha_rc=$?
                    if [[ "$sha_rc" -ne 1 ]]; then
                        mv -f "$tmp_dl" "$INSTALL_PATH"
                        chmod +x "$INSTALL_PATH"
                        ln -sf "$INSTALL_PATH" "$ALIAS_PATH" 2>/dev/null || true
                    fi
                fi
            fi
            rm -f "$tmp_dl" 2>/dev/null || true
        fi
    fi
}

update_script() {
    local next_action="${1:-}"
    msg_step "【在线更新】正在从 GitHub 官方源同步最新版本的 NodeWizard ..."
    init_tmp_dir
    local tmp_up="${NW_TMP_DIR}/nodewizard_update.sh"
    local src_used="GitHub"
    if ! curl -fsSL --max-time 15 "$SCRIPT_URL" -o "$tmp_up" 2>/dev/null; then
        msg_warn "GitHub 官方源连接超时，尝试从备用短链源 (${SHORT_URL}) 拉取..."
        src_used="备用短链"
        if ! curl -fsSL --max-time 15 "$SHORT_URL" -o "$tmp_up" 2>/dev/null; then
            rm -f "$tmp_up" 2>/dev/null || true
            msg_err "无法连接任何更新源，请检查网络后重试。"
            return 1
        fi
    fi

    if ! (bash -n "$tmp_up" 2>/dev/null && grep -q "NodeWizard" "$tmp_up" 2>/dev/null); then
        rm -f "$tmp_up" 2>/dev/null || true
        msg_err "下载的脚本未通过语法完整性校验，已中止更新。"
        return 1
    fi

    local sha_rc=0 sha_badge=""
    verify_script_sha256 "$tmp_up" || sha_rc=$?
    if [[ "$sha_rc" -eq 0 ]]; then
        sha_badge=" | SHA256 校验通过 ✅"
    elif [[ "$sha_rc" -eq 1 ]]; then
        rm -f "$tmp_up" 2>/dev/null || true
        msg_err "安全拦截：下载脚本的 SHA256 哈希与 GitHub 官方校验文件不匹配！已中止更新。"
        return 1
    else
        sha_badge=" | 仅语法校验 (远端无 .sha256)"
    fi

    local new_ver new_updated
    new_ver=$(grep -m1 '^NW_VERSION=' "$tmp_up" 2>/dev/null | cut -d'"' -f2 || echo "$NW_VERSION")
    new_updated=$(grep -m1 '^NW_UPDATED=' "$tmp_up" 2>/dev/null | cut -d'"' -f2 || echo "")
    msg_info "版本对比: ${BOLD}${YELLOW}${NW_VERSION}${NC} (${NW_UPDATED}) -> ${BOLD}${GREEN}${new_ver}${NC} (${new_updated}) [${src_used}${sha_badge}]"

    mv -f "$tmp_up" "$INSTALL_PATH"
    chmod +x "$INSTALL_PATH"
    ln -sf "$INSTALL_PATH" "$ALIAS_PATH" 2>/dev/null || true
    if [[ -f "./nodewizard.sh" && ! -d "./.git" ]]; then
        cp -f "$INSTALL_PATH" "./nodewizard.sh" 2>/dev/null || true
    fi
    msg_ok "NodeWizard 已成功更新至 ${BOLD}${GREEN}${new_ver}${NC} (快捷命令: nw / nodewiz)"
    sleep 1
    if [[ -n "$next_action" ]]; then
        exec "$INSTALL_PATH" "$next_action"
    else
        exec "$INSTALL_PATH"
    fi
}

check_environment() {
    if [[ $EUID -ne 0 ]]; then
        if command -v sudo >/dev/null 2>&1; then
            msg_warn "检测到当前以非 root 用户运行，正在尝试通过 sudo 自动提权..."
            exec sudo -E bash "$0" "$@"
        else
            msg_err "NodeWizard 必须以 root 权限运行，且当前环境未检测到 sudo 命令！请切换至 root 后重试。"
            exit 1
        fi
    fi

    init_tmp_dir

    if [[ ! -t 0 && -e /dev/tty ]]; then
        if ( : < /dev/tty ) 2>/dev/null; then
            exec < /dev/tty
        fi
    fi

    ensure_hosts_entry "false"

    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS_NAME=$ID
        OS_VER=$VERSION_ID
    else
        msg_err "无法识别当前操作系统发行版。"
        exit 1
    fi

    if [[ "$OS_NAME" != "debian" && "$OS_NAME" != "ubuntu" ]]; then
        msg_warn "当前系统检测为: $OS_NAME $OS_VER。本脚本专为 Debian 11/12+ 及 Ubuntu 22+ 深度调校。"
        read -rp "是否仍要继续？[y/N]: " confirm
        [[ "$confirm" =~ ^[Yy]$ ]] || exit 1
    fi

    ensure_shortcut_installed
}
