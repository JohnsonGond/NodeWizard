#!/usr/bin/env bash
# ==============================================================================
#                 _   _           _     __        ___                  _ 
#                | \ | | ___   __| | ___\ \      / (_)______ _ _ __ __| |
#                |  \| |/ _ \ / _` |/ _ \\ \ /\ / /| |_  / _` | '__/ _` |
#                | |\  | (_) | (_| |  __/ \ V  V / | |/ / (_| | | | (_| |
#                |_| \_|\___/ \__,_|\___|  \_/\_/  |_/___|\__,_|_|  \__,_|
#
#        🧙‍♂️ Cloud Infrastructure Node Provisioning Wizard (NodeWizard)
# ==============================================================================
# NOTE: This file is generated from src/*.sh via ./scripts/build.sh.
#       Edit modules under src/ and run ./scripts/build.sh to rebuild.
# ==============================================================================
# 适用系统: Debian 11/12+, Ubuntu 22.04/24.04+ (x86_64 / arm64)
# 核心特性:
#   1. 交互式导航: 支持全量交付、配置巡检、安全加固、仅代理核心、提取链接、IPv6治理、热升级与节点体检
#   2. 幂等与可复跑: 持久化状态文件 (/usr/local/etc/nodewizard/state.json)，无缝保留凭据、域名与个性化配置
#   3. 老机无缝热升级: 一键同步基座热补丁 (Fail2ban/自动安全更新/内核防泛洪/旧备份权限)，零 SSH 断连风险
#   4. SSH 智能感知: sshd -T 精确巡检 + 00-nodewizard.conf 高优先级加固 + 公钥强校验防锁死
#   5. IPv6 自由管控: 支持系统内核禁用、代理层出站阻断、WARP IPv6 兜底与一键恢复双栈
#   6. 动态地理与源站探测: 自动识别归属地，实测探测 Reality 伪装源站 TLS1.3/H2/RTT 及 WARP 真实出口
#   7. 深度代理分流: 纯 jq 结构化配置，优先黑洞拦截内网/BT/Geolocation 定位 API + WARP 多 Endpoint 优选
#   8. 社区生态解耦: 动态硬件调优委托 tcpfit，巡检哨兵直接拉起官方 IP-Sentinel 原生向导
# ==============================================================================

set -uo pipefail

# ── 颜色常量定义 ─────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
NC='\033[0m'

msg_info() { echo -e "${CYAN}[INFO]${NC} $*"; }
msg_ok()   { echo -e "${GREEN}[ OK ]${NC} $*"; }
msg_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
msg_err()  { echo -e "${RED}[ERR ]${NC} $*"; }
msg_step() { echo -e "\n${BOLD}${BLUE}==>${NC} ${BOLD}$*${NC}"; }

NW_VERSION="v2.7.7"
NW_UPDATED="2026-12-03"
XRAY_CLASSIC_VER="v26.7.28"
DEFAULT_SAFE_USER="safeuser"
SCRIPT_URL="https://raw.githubusercontent.com/JohnsonGond/NodeWizard/main/nodewizard.sh"
SCRIPT_SHA256_URL="https://raw.githubusercontent.com/JohnsonGond/NodeWizard/main/nodewizard.sh.sha256"
SHORT_URL="https://nw.531555.xyz"
INSTALL_PATH="/usr/local/bin/nw"
ALIAS_PATH="/usr/local/bin/nodewiz"
STATE_DIR="/usr/local/etc/nodewizard"
STATE_FILE="${STATE_DIR}/state.json"
CF_ENV_FILE="${STATE_DIR}/cf_api.env"
CERT_DIR="/usr/local/etc/xray/certs"
CERT_FULLCHAIN="${CERT_DIR}/fullchain.pem"
CERT_PRIVKEY="${CERT_DIR}/privkey.pem"
HY2_NFT_FILE="/etc/nftables.d/nodewizard-hy2.nft"
HY2_HOP_SERVICE="/etc/systemd/system/nodewizard-hy2-hop.service"
NW_TMP_DIR=""

# Cloudflare WARP 备选 Endpoint 列表 (优先 2408，遇机房限速/阻断自动轮询)
WARP_ENDPOINTS=(
    "162.159.192.1:2408"
    "162.159.193.1:2408"
    "162.159.192.1:500"
    "162.159.193.1:1701"
    "162.159.192.1:4500"
    "162.159.193.1:854"
)

# 全局状态变量初始化 (防 set -u 未定义报错)
MAINT_USER=""
TARGET_SSH_PORT=""
OLD_SSH_PORT=""
IPV6_STRATEGY="1"
XRAY_CORE_TRACK=""
XRAY_PORT="443"
REALITY_TARGET=""
REALITY_SNI=""
VLESS_UUID=""
REALITY_PRIV_KEY=""
REALITY_PUB_KEY=""
REALITY_SHORT_ID=""
SERVER_IP="127.0.0.1"
NODE_IPV6=""
NODE_CC="US"
NODE_COUNTRY="United States"
NODE_CITY="Los Angeles"
NODE_ISP="Cloud Provider"
NODE_FLAG="🇺🇸"
OS_NAME="linux"
OS_VER=""

# ── 0. 安全临时目录、持久化状态与基础公共工具函数 ─────────────────────────────
init_tmp_dir() {
    if [[ -z "${NW_TMP_DIR:-}" || ! -d "$NW_TMP_DIR" ]]; then
        NW_TMP_DIR=$(mktemp -d /tmp/nodewizard.XXXXXX)
        chmod 700 "$NW_TMP_DIR" 2>/dev/null || true
    fi
}

cleanup_tmp() {
    if [[ -n "${NW_TMP_DIR:-}" && -d "$NW_TMP_DIR" ]]; then
        local f
        for f in "$NW_TMP_DIR"/*ed25519* "$NW_TMP_DIR"/*emergency* "$NW_TMP_DIR"/*warp_creds* "$NW_TMP_DIR"/*warp_probe*; do
            [[ -f "$f" ]] && (shred -u "$f" 2>/dev/null || rm -f "$f")
        done
        rm -rf "$NW_TMP_DIR" 2>/dev/null || true
    fi
}
trap cleanup_tmp EXIT INT TERM

state_get() {
    local key="$1"
    local default_val="${2:-}"
    if [[ -f "$STATE_FILE" ]] && command -v jq >/dev/null 2>&1; then
        local val
        val=$(jq -r --arg k "$key" '.[$k] // empty' "$STATE_FILE" 2>/dev/null || echo "")
        if [[ -n "$val" ]]; then
            echo "$val"
            return 0
        fi
    fi
    echo "$default_val"
}

state_set() {
    local key="$1"
    local val="$2"
    command -v jq >/dev/null 2>&1 || return 0
    mkdir -p "$STATE_DIR" 2>/dev/null || return 0
    chmod 700 "$STATE_DIR" 2>/dev/null || true
    local tmp_state
    init_tmp_dir
    tmp_state="${NW_TMP_DIR}/state.json.tmp"
    if [[ -f "$STATE_FILE" ]] && jq empty "$STATE_FILE" >/dev/null 2>&1; then
        jq --arg k "$key" --arg v "$val" '.[$k] = $v' "$STATE_FILE" > "$tmp_state" 2>/dev/null || return 0
    else
        jq -n --arg k "$key" --arg v "$val" '{($k): $v}' > "$tmp_state" 2>/dev/null || return 0
    fi
    chmod 600 "$tmp_state" 2>/dev/null || true
    mv -f "$tmp_state" "$STATE_FILE" 2>/dev/null || true
}

url_encode() {
    local raw="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -rn --arg s "$raw" '$s | @uri' 2>/dev/null
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$raw" 2>/dev/null
    else
        echo "${raw// /%20}"
    fi
}

is_valid_ipv4() {
    local ip="$1"
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    local -a octets=($ip)
    local o
    for o in "${octets[@]}"; do
        (( 10#$o >= 0 && 10#$o <= 255 )) || return 1
    done
    return 0
}

ensure_hosts_entry() {
    local verbose="${1:-false}"
    local curr_hn
    curr_hn=$(hostname 2>/dev/null || echo "")
    [[ -z "$curr_hn" ]] && return 0

    if awk -v h="$curr_hn" '$1 == "127.0.0.1" { for (i=2; i<=NF; i++) if ($i == h) found=1 } END { exit (found ? 0 : 1) }' /etc/hosts 2>/dev/null; then
        return 0
    fi

    if grep -qE '^127\.0\.0\.1[[:space:]]+localhost([[:space:]]|$)' /etc/hosts 2>/dev/null; then
        local tmp_hosts
        init_tmp_dir
        tmp_hosts="${NW_TMP_DIR}/hosts.tmp"
        awk -v h="$curr_hn" '
            !done && /^127\.0\.0\.1[[:space:]]+localhost([[:space:]]|$)/ {
                print $0 " " h
                done = 1
                next
            }
            { print }
        ' /etc/hosts > "$tmp_hosts" 2>/dev/null && cat "$tmp_hosts" > /etc/hosts 2>/dev/null || true
    else
        printf '127.0.0.1 localhost %s\n' "$curr_hn" >> /etc/hosts 2>/dev/null || true
    fi
    [[ "$verbose" == "true" ]] && msg_ok "已自动补全 /etc/hosts 本机主机名映射 (${curr_hn})"
}

apply_kernel_ipv6_state() {
    local mode="$1" # disable | enable
    if [[ "$mode" == "disable" ]]; then
        cat <<EOF > /etc/sysctl.d/99-disable-ipv6.conf
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
        sysctl -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv6.conf.lo.disable_ipv6=1 >/dev/null 2>&1 || true
        sysctl --system >/dev/null 2>&1 || true
    else
        rm -f /etc/sysctl.d/99-disable-ipv6.conf
        sysctl -w net.ipv6.conf.all.disable_ipv6=0 net.ipv6.conf.default.disable_ipv6=0 net.ipv6.conf.lo.disable_ipv6=0 >/dev/null 2>&1 || true
        sysctl --system >/dev/null 2>&1 || true
    fi
}

# 校验 SSH 公钥文本 (返回过滤后的有效公钥行；若无有效公钥则返回非零)
validate_ssh_pubkey() {
    local raw_input="$1"
    local valid_lines=()
    local line
    init_tmp_dir
    local tmp_pub="${NW_TMP_DIR}/check_key.pub"
    while IFS= read -r line; do
        line=$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [[ -z "$line" || "$line" == \#* ]] && continue
        printf '%s\n' "$line" > "$tmp_pub"
        if ssh-keygen -lf "$tmp_pub" >/dev/null 2>&1; then
            valid_lines+=("$line")
        fi
    done <<< "$raw_input"
    rm -f "$tmp_pub" 2>/dev/null || true

    if [[ ${#valid_lines[@]} -gt 0 ]]; then
        printf '%s\n' "${valid_lines[@]}"
        return 0
    fi
    return 1
}

# 辅助函数: 计算可用随机高位端口 (>30000)
get_random_high_port() {
    local port
    while true; do
        port=$(shuf -i 35000-65000 -n 1)
        if ! ss -tuln 2>/dev/null | grep -qE ":${port}([[:space:]]|$)"; then
            echo "$port"
            return
        fi
    done
}

# 辅助函数: 精确读取当前生效的 SSH 配置 (sshd -T 优先)
get_effective_sshd_opt() {
    local opt_key="$1"
    if command -v sshd >/dev/null 2>&1; then
        sshd -T 2>/dev/null | awk -v k="$opt_key" 'tolower($1) == tolower(k) { print tolower($2); exit }' || echo ""
    else
        echo ""
    fi
}

get_current_ssh_port() {
    local current_port=22
    local p=""
    p=$(get_effective_sshd_opt "port")
    if ! [[ "$p" =~ ^[0-9]+$ ]]; then
        p=""
    fi
    if [[ -z "$p" ]]; then
        p=$(ss -tlnp 2>/dev/null | grep -E 'users:\(\("sshd"' | awk '{print $4}' | awk -F':' '{print $NF}' | grep -E '^[0-9]+$' | head -n1 || echo "")
    fi
    if [[ -z "$p" ]]; then
        p=$(grep -RhE "^[[:space:]]*Port[[:space:]]+[0-9]+" /etc/ssh/sshd_config.d/ /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' | head -n1 || echo "")
    fi
    [[ -n "$p" ]] && current_port="$p"
    echo "$current_port"
}

# 辅助函数: 探测已有具备 sudo 权限的非 root 用户
detect_existing_sudoers() {
    local sudoers=()
    while IFS=: read -r username _ uid _ _ home shell; do
        if [[ "$uid" -ge 1000 && "$uid" -lt 65000 && "$shell" != */nologin && "$shell" != */false ]]; then
            if id -nG "$username" 2>/dev/null | grep -qw -E "sudo|wheel" || grep -rq "^[[:space:]]*${username}[[:space:]]" /etc/sudoers /etc/sudoers.d/ 2>/dev/null; then
                sudoers+=("$username")
            fi
        fi
    done < /etc/passwd
    echo "${sudoers[@]}"
}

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
