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

NW_VERSION="v2.7.5"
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
