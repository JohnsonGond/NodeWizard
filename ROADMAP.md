# 🗺️ NodeWizard Roadmap & Engineering Tracker

本文档是 NodeWizard 的长期演进与开发进度总账（Single Source of Truth），完整记录已确认的架构决策、已落地的安全/功能改动以及后续分阶段计划，确保跨会话协作不丢失任何上下文与细节。

---

## 🧭 已确认的核心架构决策

1. **模块化开发 + 单文件打包发布**：源码按职责拆分为 [`src/`](./src/) 下的独立模块，通过 [`scripts/build.sh`](./scripts/build.sh) 自动拼接生成根目录 [`nodewizard.sh`](./nodewizard.sh) 与校验文件 [`nodewizard.sh.sha256`](./nodewizard.sh.sha256)，兼顾开发可维护性与用户端 `curl | bash` 一键运行的零依赖体验；由 GitHub Actions CI 强制校验一致性与单元测试。
2. **多协议路线选定「方案 A（纯 Xray 单核扩展）」**：优先保持 Xray 单进程、单配置、统一路由/WARP/IPv6 治理矩阵，不增加第二代理核心的维护复杂度；AnyTLS 因 Xray-core 官方明确不计划支持（`XTLS/Xray-core#5089`），暂不纳入主线，相关多核方案存档于「Future / Optional」。
3. **老 VPS 平滑升级策略**：所有基座层加固更新均通过幂等、零 SSH 断连风险的 `apply_base_patches`（`nw patch` 并集成进 `nw upgrade`）自动同步至已部署的老节点，绝不改动既有 SSH 端口/账户/密钥，也不破坏已有 UUID/Reality 凭据。
4. **精简双模式 ACME 真证书策略（用于 v2.7+ Hysteria2 / XHTTP）**：仅在启用依赖标准 TLS 的协议时按需触发（纯 VLESS-Reality 无需证书/域名）；为彻底规避自签证书中间人风险并保持运维极简，**仅保留两种真 CA 证书签发模式**（全链路客户端严格 `skip-cert-verify: false`）：
   - **模式 1（首选推荐）Cloudflare API DNS-01**：最小权限 Token（仅 `Zone:DNS:Edit`，`0600` 持久化），全程零 80 端口暴露、支持 SAN 多域名 / 泛域名一证通吃、同时兼容灰云直连与小黄云 CDN 回源、`acme.sh` 每 60 天静默自动续签并重载 Xray
   - **模式 2（免 Token 备用）HTTP-01**：适用于灰云直连域名，仅在签发瞬间临时放行 `80/tcp` 并在签完后立即回收
5. **UDP 缓冲区与 `tcpfit` 零冲突原则**：启用 Hysteria2 时仅在 `net.core.rmem_max`/`wmem_max < 8MB` 时写入低优先级 `/etc/sysctl.d/50-nodewizard-udp.conf` 兜底，绝不覆盖或降级 `tcpfit` 写入的高优先级 `99-` 调优参数。

---

## ✅ v2.6.0 — 安全基座加固、Bug 清零与运维诊断（已合并 PR #1）

- [x] **修复策略 3（IPv6 走 WARP）路由绕过漏洞**：将 `geolocation`、`geoip:private`、`bittorrent` 黑洞严格置于 `::/0` 之前
- [x] **供应链更新源优先级修正**：GitHub 官方源优先，短链 `nw.531555.xyz` 降级为备用
- [x] **临时文件与凭据权限加固**：`0700` 随机临时目录 + `trap EXIT/INT/TERM` 自动粉碎清理；`config.json.bak_*` 强制 `0640` 并仅保留最近 5 份
- [x] **Xray 最小权限 systemd 沙箱**：移除冗余 `CAP_NET_ADMIN`/`CAP_NET_RAW`，仅保留 `CAP_NET_BIND_SERVICE` + `ProtectSystem=strict` / `ProtectHome=true` / `PrivateTmp=true` / `Restart=on-failure`
- [x] **SSH 加固与防锁死**：`ssh-keygen -lf` 公钥强校验、复用已有用户支持保持现有公钥、非破坏性合并 `/root/.ssh/authorized_keys`、用户名校验 + `visudo -cf`、高优先级 `/etc/ssh/sshd_config.d/00-nodewizard.conf`、`sshd -T` 精准巡检
- [x] **系统基座修复**：补齐 `python3-systemd` 与 Fail2ban `banaction = ufw` 联动并校验激活状态；写入 `20auto-upgrades` 启用 `unattended-upgrades`；适配 Btrfs/容器 Swap 与非 `systemd-resolved` DNS；修复 `/etc/hosts` 补全与菜单 `[4]` 漏放行 UFW 端口
- [x] **代理细节优化**：支持保留/检测非 443 端口、移除空 `shortId`、收敛 WARP 域名（剔除过宽的 `gstatic.com`/`googleusercontent.com`）、模糊解析 `xray wg`、IPv4 校验 + HTTPS 地理源、RFC 3986 `url_encode`
- [x] **持久化与新诊断能力**：`/usr/local/etc/nodewizard/state.json`（`0600`）持久化绑定域名/端口/日志开关；Reality 伪装源站实测探测（TLS 1.3 / ALPN `h2` / RTT）；新增 `nw test`、`nw log`、`nw link --qr` 与 Access Log `none` 隐私开关

---

## ✅ v2.6.5 — 模块化重构、老机平滑热升级与深化优化（已合并 PR #2）

- [x] **源码模块化与自动化构建/CI**：拆分 `src/00-header.sh` ~ `src/99-main.sh` + `scripts/build.sh` 自动打包 `nodewizard.sh` & `nodewizard.sh.sha256` + `tests/test_nodewizard.sh` + GitHub Actions CI
- [x] **老 VPS 零断连基座热补丁 (`nw patch` & 集成进 `nw upgrade`)**：不改 SSH 端口/用户/公钥，自动为老机器补齐 `20auto-upgrades`、Fail2ban `banaction=ufw`、内核防泛洪/MPTCP sysctl、历史 `.bak_*` 权限收敛（`0640` + 保留 5 份）、同端口 `00-nodewizard.conf` 兜底与 `state.json` 回填
- [x] **节点域名与个性化档案管理 (`nw domain`)**：支持老机补录/修改直连域名、中继域名、节点展示别名 (`node_alias`) 与 Clash `dialer-proxy` 预设中继名 (`dialer_proxy_name`)
- [x] **WARP 真实连通性实测 + 多 Endpoint 自动优选**：通过临时本地 Xray SOCKS5 实测 `cloudflare.com/cdn-cgi/trace` 验证 `warp=on` 与真实出口 IP，遇机房 UDP 2408 阻断自动轮询多组备选 Endpoint 并持久化；集成进部署与 `nw test`
- [x] **Xray `config.json` 纯 `jq` 结构化构造 (`build_xray_config_json`)**：淘汰脆弱 heredoc 拼接，为 v2.7 动态增删多协议入站与多用户打好地基
- [x] **供应链 SHA256 校验**：`nw update` 与快捷命令初始化自动核验 GitHub `nodewizard.sh.sha256`，哈希不匹配立即安全拦截，并展示版本变更对比
- [x] **Fail2ban 快捷查封与一键解封 (`nw ban`)**：支持 `nw ban list`、`nw ban unban <IP>` 及交互菜单 `[8] -> [3]`

---

## ✅ v2.7.0 — 方案 A 第一期：双模式 ACME 真证书 + Xray 原生 Hysteria2（已合并 PR #3）

- [x] **双模式 ACME 真证书管理模块 (`src/55-cert.sh` / `nw cert`)**
  - [x] 模式 1（首选推荐）：ACME 真证书 — Cloudflare API DNS-01（Token 掩码输入并 `0600` 持久化、支持多域名 SAN / 泛域名一证通吃、零 80 端口暴露、60 天静默续签重载 Xray）
  - [x] 模式 2（备用）：ACME 真证书 — HTTP-01（默认带出已绑直连子域名，签发时临时放行 80/tcp 签完立即回收）
  - [x] 统一证书目录与权限隔离（`/usr/local/etc/xray/certs/` `root:xray 0640`，与 `/usr/local/etc/nodewizard/` `0700 root:root` 彻底隔离），复跑自动识别复用不重复签发
- [x] **Xray 原生 Hysteria2 入站 (`443/udp` / `nw hy2` / 主菜单 `[9]`)**
  - [x] 基于 Xray-core v26.3.27+ 原生 `protocol: "hysteria"` Inbound，与 VLESS-Reality (`443/tcp`) 共用 443 端口，100% 共享现有路由/WARP/IPv6 策略
  - [x] 自动放行 UFW `443/udp` 并配置 `tcpfit` 兼容的 UDP 缓冲区最低下限（`50-nodewizard-udp.conf` `>= 8MB`）
  - [x] 可选 Salamander UDP 流量混淆（Xray `finalmask` 框架）与可选 Brutal 带宽上限（默认自适应 BBR）
  - [x] 可选独立表 `nftables` UDP 端口跳跃（`inet nodewizard_hy2` + `nodewizard-hy2-hop.service` 开机持久化，不干扰 UFW）
  - [x] 自动导出严格校验证书（`skip-cert-verify: false`）的 Clash Meta (Mihomo) YAML、`hysteria2://` 链接与终端二维码，并接入 `nw status` 与 `nw test` 实时体检

---

## ✅ v2.7.5 — 方案 A 第二期：VLESS + XHTTP（CDN 急救保底通道）（当前）

- [x] **VLESS + XHTTP（SplitHTTP）双模式入站 (`nw xhttp` / 挂载至主菜单 `[9]`)**
  - [x] 模式 1（推荐）：绑定独立小黄云子域名（如 `xxx-cdn.domain.com`）过 Cloudflare CDN 回源（默认 `8443/tcp` + ACME 真证书，支持 `2053/2083/2087/2096/8443` 原生 CF HTTPS 端口免 Origin Rules，严格 `Full (strict)`）
  - [x] 模式 2（可选）：VLESS + XHTTP + Reality 直连备用模式（免域名、免证书、复用现有 Reality 密钥对）
  - [x] 智能证书 SAN / 泛域名覆盖检测 (`cert_covers_domain`)：若已有 Hysteria2 证书未覆盖 CDN 子域名，自动引导 Cloudflare DNS-01 合并签入实现一证通吃，不中断现有 Hysteria2
  - [x] 自动生成 Clash Meta (Mihomo) `network: xhttp` + `xhttp-opts` YAML、`vless://` 分享链接与二维码，并接入 `nw status` 与 `nw test` 监听及 SAN 覆盖核验

---

## 🛠️ v2.8.0 — 运维与客户端生态增强（规划中）

- [ ] **多设备 / 多用户凭证管理 (`nw user`)**：按设备/成员独立增删 UUID、单设备吊销、可选接 Xray Stats API 查看流量统计
- [ ] **干净卸载与回滚 (`nw uninstall`)**：一键安全卸载 Xray/规则/定时任务并恢复基础防火墙配置
- [ ] **客户端导出格式补全**：新增 **sing-box JSON 出站片段** 导出与 **标准 Base64 订阅** 输出
- [ ] **深度体检增强 (`nw test`)**：补充外部入站端口可达性自检、PQC 轨道下源站 `X25519MLKEM768` 兼容性探测、以及主流 AI / 流媒体基本连通性快检
- [ ] **Release Tag + 第三方脚本版本锁定**：支持 `nw update` 锁定 GitHub Release Tag，并为 `tcpfit` / `IP-Sentinel` 提供版本/哈希确认提示

---

## 🧪 Future / Optional — 远期与备选方案（按需评估）

- [ ] **定时自动维护与告警**：`systemd timer` 每周自动更新 GeoIP/GeoSite 并平滑重载；可选 Telegram Bot / Webhook 告警（SSH 登录、Fail2ban 封禁、证书即将过期）
- [ ] **非交互 / 无人值守批量部署**：支持环境变量与 CLI Flag 一键全自动部署多台 VPS（`NW_SSH_PORT=... nw deploy --yes`）
- [ ] **备选多协议方案 B（副核回环接入）**：如需支持 **AnyTLS** 或官方原版 **Hysteria2**，按需挂载轻量副核（`sing-box` / `anytls-go` / 官方 `hysteria`）并将出站回环转发至 Xray `127.0.0.1` 内部入站，继续 100% 复用唯一 Xray 路由、WARP 与 IPv6 治理矩阵
- [ ] **备选多协议方案 C（Xray / sing-box 双主核可选）**：部署时可选 `Xray` 或 `sing-box` 作为主核（采用 `.srs` rule-set 路由体系一站式覆盖 VLESS-Reality + Hysteria2 + AnyTLS + TUIC v5）
