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
