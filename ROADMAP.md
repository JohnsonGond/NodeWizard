# 🗺️ NodeWizard Roadmap

本文档记录 NodeWizard 的分阶段演进规划，坚持**极简、低维护复杂度、高可靠、单核心优先**的原则。

---

## ✅ v2.6.0 — 安全基座加固、Bug 清零与运维体验升级（当前）

- **路由与安全修复**
  - 修复 IPv6 策略 3（`::/0 -> warp`）下内网 `geoip:private`、`bittorrent` 与 `geolocation` 黑洞被绕过的规则顺序漏洞
  - 供应链更新源改为 GitHub 官方源优先，短链仅作备用降级
  - 临时私钥与 WARP 凭据统一落盘于 `0700` 随机临时目录并绑定 `trap EXIT/INT/TERM` 自动粉碎清理；`config.json` 备份强制 `0640` 权限并仅保留最近 5 份
  - 收紧 Xray systemd 沙箱至最小权限（仅 `CAP_NET_BIND_SERVICE` + `ProtectSystem=strict` / `ProtectHome=true` / `PrivateTmp=true` / `Restart=on-failure`）
  - 移除 Reality `shortIds` 空串与过宽的 `gstatic.com` / `googleusercontent.com` WARP 规则
- **SSH / 系统基座修复**
  - 引入 `ssh-keygen -lf` 公钥强校验、非破坏性合并 `/root/.ssh/authorized_keys`、`visudo -cf` 原子校验
  - 采用 `/etc/ssh/sshd_config.d/00-nodewizard.conf` 高优先级配置 + `sshd -T` 精确巡检
  - 补齐 `python3-systemd` 与 `banaction = ufw` 联动，激活 `unattended-upgrades`，适配 Btrfs / 容器 Swap 与非 `systemd-resolved` 系统
  - 修复菜单 `[4]` 单独部署代理时漏放行 UFW 端口与端口硬编码 443 的问题
- **体验与诊断增强**
  - 新增状态持久化 `/usr/local/etc/nodewizard/state.json`（永久记忆绑定域名、监听端口、Access Log 开关）
  - 新增 Reality 伪装源站实测探测（TLS 1.3 / ALPN `h2` / TCP RTT）
  - 新增 `nw test`（节点体检）、`nw log`（日志与 Fail2ban 状态）、`nw link --qr`（终端二维码）与 Access Log 隐私无日志切换

---

## 🎯 v2.7.0 — 方案 A：纯 Xray 单核多协议扩展（下一阶段）

保持 **Xray 单核心、单进程、统一路由与 IPv6/WARP 分流矩阵**，不引入额外代理二进制与运维复杂度：

1. **轻量 TLS 证书管理模块**
   - 支持「免域名快速自签证书」与「域名 ACME 自动签发/续期（HTTP-01 / DNS-01）」双模式
   - 统一存放与权限管理（`root:xray 0640`），自动续期后平滑重载 Xray
2. **Xray 原生 Hysteria2 入站（`443/udp`）**
   - 利用 Xray-core v26.3.27+ 原生 Hysteria2 入站与传输层能力，与 VLESS-Reality（`443/tcp`）复用 443 端口
   - 支持可选 Salamander 混淆（`finalmask`）、内核 UDP 缓冲区调优（`rmem_max` / `wmem_max`）以及可选 `nftables` UDP 端口跳跃（Port Hopping）
   - 自动生成 Clash Meta (Mihomo) YAML 与 `hysteria2://` 分享链接 / 二维码
3. **VLESS + XHTTP（SplitHTTP）入站**
   - 支持 Reality 模式或绑定域名过 Cloudflare CDN，作为直连 IP 突发封锁时的保底急救通道
4. **节点管理增强**
   - 多设备 / 多用户 UUID 增删与单设备吊销（`nw user`）
   - WARP 隧道连通性实测与多 Endpoint 备选切换

---

## 🧪 Future / Optional — 备选演进方案（按需评估）

以下方案涉及引入第二代理核心或双核心架构，当前为控制故障面与维护成本暂不实施，作为未来可选方向存档：

- **备选方案 B：Xray 主核 + 按需旁路副核（本地回环共享分流）**
  - 如未来确有强需求部署 **AnyTLS**（Xray-core 官方已明确不计划支持）或官方原版 **Hysteria2**，可按需挂载轻量副核（如 `sing-box` / `anytls-go` / 官方 `hysteria`）
  - 副核出站统一回环转发至 Xray `127.0.0.1` 内部入站，从而继续 100% 复用唯一的 Xray 路由、Geolocation 黑洞、WARP 隧道与 IPv6 四档治理策略
- **备选方案 C：Xray / sing-box 双主核可选引擎**
  - 在将单文件脚本模块化拆分后，提供部署时选择 `Xray` 或 `sing-box` 作为主核的能力（一套配置覆盖 VLESS-Reality + Hysteria2 + AnyTLS + TUIC v5，采用 `.srs` rule-set 路由体系）
- **其他可选运维能力**
  - `systemd timer` 定时更新 GeoIP / GeoSite 规则库并平滑重载
  - 可选 Telegram Bot / Webhook 告警（SSH 登录、Fail2ban 封禁、证书到期）
  - 环境变量驱动的非交互批量部署模式
