OpenWrt `@OPENWRT_REF@` · H3C Magic RC3000 v1（丝印 HW-B）· 高通 NSS 硬件加速

## 本版内容

- **EasyTier 2.7.0 精简版（easytier-mini）**：核心换成官方 `easytier-mini` 精简二进制（约 4.5 MB，原完整版解包后约 18 MB），闪存和常驻内存都明显下降；`luci-app-easytier` 配置界面照常保留，入口在 LuCI 的 **VPN → EasyTier**
  - `/usr/bin/easytier-core` 是一个兼容层：把 LuCI 传来的参数自动翻译成 mini 接受的 TOML 配置，用户原有的网络名/密钥/虚拟 IP/对端等设置照常生效，无需改配置
  - `easytier-cli` 保留，所以「连接信息」状态页（节点/对端/路由）照常可查
  - **注意 mini 是官方 POC**：只保留核心组网能力（TCP/UDP 隧道、TUN、DHCP、STUN、UDP 打洞、AES-GCM）。完整版特有的功能（KCP/QUIC/WG、端口转发、出口节点、mapped listener、protobuf 反射等）在 mini 下会被忽略并在日志里说明；同一台机器只能跑一个 mini 实例（管理端口固定 15888）
- **不含 `easytier-web`**：Web 控制台是另一份独立二进制（十几 MB），本固件不带
- 高通 NSS 硬件加速（ECM / Wi-Fi offload / SQM）、Argon 主题、SONiC Fullcone NAT（默认关闭）
- **无线不再预置 mesh 接口**：原来的无线配置带一个禁用的 802.11s vif（`mesh_id 'pzl8-mesh'`），它在 LuCI 的「无线」页里照样占一行，射频起来时还会去尝试分配 mesh vdev、失败就重试。现在只有 2.4G / 5G 两个 AP；需要 mesh 时按 `etc/config/wireless` 里的注释显式建，并把信道钉死
- **内置 OpenAppFilter 验证版**（`luci-app-oaf` + `appfilter` + `kmod-oaf`）：从源码编译、**默认开启**，入口在 **服务 → OAF行为管理**。这版专门用来实测一件事——OAF 的 DPI 到底能不能拦住被 NSS 加速的流量（详见下方"验证版说明"）
- **不再内置 Adblock Fast**：上一版的域名层过滤已移除
- **修复在线装包**：固件原来的软件源里有一条 `pzl8` 死链（指向不存在的地址），导致 `apk` 每次都报 `unexpected end of file`、装不了任何在线包。已去掉这条死源、补上官方 packages/luci 源，现在可以正常 `apk add`
- **系统 → 管理权 → HTTP(S) Access 新增端口设置**：可直接改 HTTP 端口（默认 80）与 HTTPS 端口（默认 443），IPv4 与 IPv6 的监听地址同步修改
- **网络 → 防火墙 → 通用设置新增「允许外网通过 IPv6 访问路由器」开关**：开启后放行来自 wan 区域的 IPv6 入站流量访问路由器本身（LuCI 管理页、SSH、ping 等），关闭即撤销
- **无线设备设置页新增「自动选信道时避开 DFS」勾选项（默认选中）**：5G 信道选「自动」时 ACS 只在非 DFS 信道里选，不会落到 DFS 段；`98-5g-non-dfs` 会给保留的旧配置补上这个默认

## OAF 验证版：请这样测

这版把 OAF 从源码编译进固件（`kmod-oaf` 用**同一轮内核**编译，所以不存在在线装包时的 vermagic 不匹配），并且**默认开启**四项功能——为的是一次测清楚"它到底拦不拦得住 NSS 加速流量"。

**背景**：OAF 作者本人说过（issue #287）：NAT 卸载会把包直接转发出去、不经过 OAF 的 DPI 模块。本机的 NSS 硬件加速就是这类快速路径。所以存在两种可能：OAF 拦得住（理想），或完全拦不住（白占空间）。这版就是来验的，不是最终版。

**测法**（刷机后）：

1. 手机连本路由器 WiFi，确认能正常上网
2. LuCI → **服务 → OAF行为管理 → 设置**，确认「开启应用过滤」等已开（默认开）
3. 在「特征库」页点「更新列表」，再点目标版本旁的「切换」；或用基础库直接测
4. 加一条规则：选一个明显的 App（如"抖音"）或网站 → 动作"禁止"，对所有设备生效
5. 用手机实测该 App / 网站是否被拦（HTTP 的网站最容易验证，如先拿 `google.com` 之类直连站点试）
6. SSH 取加速计数，确认测试期间 NSS 确实在加速：

```sh
cat /sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count
grep -E 'ipv4_(rx|tx)_(pkts|bytes).*special' /sys/kernel/debug/qca-nss-drv/stats/ipv4
```

**判读**：

| 结果 | 含义 | 下一步 |
|---|---|---|
| 规则生效拦住了 + 加速计数 > 0 | DPI 与 NSS 真共存 | 保留 OAF，做正式版 |
| 拦不住 + 加速计数 > 0 | DPI 看不到 NSS 加速流（作者说的那种） | 去掉 OAF，回到 DNS 层方案 |
| 拦住了但加速计数归零 | 靠关掉 NSS 换来的，吞吐会腰斩 | 去掉 OAF |

测完告诉我结果，我再按结论出最终版。注意 QUIC（UDP 443）会让 App 识别失效，测的时候优先用普通 HTTPS 网站，别用 YouTube/Instagram 这类强 QUIC 的。

## 本版修的 5G 问题

上游 Quens 项目的实测结论：5G 在 160 MHz / DFS 信道下，mac80211 会直接拒绝扫描（`iw scan` 返回 `Resource busy`），LuCI 的信道分析只剩本地 AP；hostapd 还要先跑 62 秒雷达检测才发 beacon。HE80 + 36–48 + 国家码 CN 没有这两个问题。

- 出厂配置固定 `HE80 / 信道 36 / country CN`，构建时加断言，防止回退到 160 MHz 或 DFS 信道
- 新增 `98-5g-non-dfs`：刷机后即使你保留了旧配置，也会把世界域、160 MHz、DFS 信道纠正回来，并给 5G 补上 `acs_exclude_dfs=1`（自动选信道只在非 DFS 里选，扫描不再被拒）；SSID 与密钥不动
- **不取消 NSS 卸载**：5G 吞吐保持不变，扫描和开机等待按上游的解法处理

## 概览页新增「在线客户端」列表

这块板子的 phy 编号不稳定，一次 `wifi reload` 就可能把 phy0/phy1 对调。原生的「状态 → 无线」表格按 ubus 报的 radio 名给客户端分组，phy 一交换，连 5G 的设备就被算进 2.4G 那一栏，看起来像"连 5G 也显示 2.4G"。

- **「状态 → 概览」新增「在线客户端」卡片**：列出当前**所有在线客户端**——主机名、IP、MAC、频段、信号、SSID，随概览页自动刷新；无线的标为 `2.4G` / `5G`，有线的标为「有线」
- **不只依赖 DHCP**：DHCP 租约 + 内核邻居表（ARP）双来源合并，**设置了静态 IP、不走 DHCP 的在线终端也能显示**（标为「有线」）；同一个设备按 MAC 去重
- **频段按配置静态判定**：走 `wifi-iface → radio → band` 这份固定映射，不依赖会交换的 phy，所以连 5G 的客户端稳定显示 `5G`、连 2.4G 的显示 `2.4G`；构建时加断言防止回退到按 radio 名分组

## 概览页显示问题

- **「在线客户端」卡片以前只显示一句 `[object Promise]`**：`render()` 返回了 Promise，而概览页只等 `load()`，`render()` 的返回值被原样塞进 DOM。异步查询已全部挪到 `load()`，表格恢复正常
- **「空闲交换区」那条塞满的进度条**：上游按「空闲占比」画，而本机 zram 交换区（85 MiB，取 MemTotal 一半）从没被写过，于是 `85.00 MiB / 85.00 MiB (100%)` 配一条满条，看着像已经耗尽。这一行现在叫「交换分区」并**按已用显示**：空闲时是 `0 B / 85.00 MiB (0%)`、空进度条
- **静态 IP 的有线设备不在列表里**：`luci.pzl8` 的邻居表把 ARP 条目打成裸数组回给 LuCI，而 rpcd 只接受顶层 JSON 对象——调用在传输层就判成 `INVALID_ARGUMENT`，前端 `resolveDefault` 又把它当成"没有邻居"吞了，于是只有 DHCP 租约的设备能显示。现在回 `{"neighbors":[...]}`，静态 IP 有线设备按 ARP 表进来

## 本版为「开 EasyTier 后 WiFi 掉速」所做的改动

- **MTU 默认 1380 → 1400**：原来 `mtu` 选项为空时用的是 core 内置的 1380，隧道里每个字节多约 7% 的包数，且在会丢 ICMP 的路径上是典型的黑洞症状
- **显式开启多线程**：`multi_thread=1`、`multi_thread_count=2`。EasyTier 2.7.0 上游把默认值改成了开，但这份 LuCI 启动脚本在选项为空时会**显式传 `--multi-thread false`**——等于在这台 2 核机器上用单核跑隧道加解密。界面里那个勾选框现在默认是勾上的
- **启动时先等 NSS 自检窗口结束**：`nss-offload` 开机时放 `/etc/nss-boot-pending`，25 秒后复查 NSS 核与 eth0 是否起来；本脚本与它同为 `START=99`，原来 5 秒后就重载 network/firewall，正好重建它要读的接口。一旦被判成 LAN 不通，它会写下 `/etc/nss-disabled`，**之后每次开机整机都走 CPU 慢路径，WiFi 吞吐腰斩**。现在先等这个标记消失（最多 60 秒）再动网络
- **`network.EasyTier` 改为幂等**：接口已存在且指向同一个 tun 与 IP 就不删不建，少掉每次开机的一次整份 network reload
- **新增 `/etc/sysctl.d/45-easytier.conf`**：隧道 socket 收发缓冲上限提到 8 MB（内核默认 208 KiB，600 Mbit/s × 30 ms 的 BDP 约 2.2 MB，缓冲先满就先丢包）、`tcp_mtu_probing=1`（防 PMTU 黑洞）、`tcp_slow_start_after_idle=0`

- **`network.EasyTier` 只 `ifup`，不再整份 reload**：原来建好接口后跑 `/etc/init.d/network reload`，会把 br-lan 重建一遍，无线 vif 跟着重新评估——5G 的 BSS 就在那一刻消失再回来

以上全部是**默认值**，LuCI 里仍可逐项改回；sysctl 那份直接改文件即可。

## 关于 5G 要等一会儿才出现

这是平台时序，不是本版引入的：ath11k 在开机约 **25 秒**时把数据面交给 NSS（说明写在 `/etc/modules.d/32-qca-nss-drv` 里），射频在那之后才真正能收能发，hostapd 的 BSS 也就等到那时才开始发 beacon。本版能做的是**不额外再把它打断一次**——上面那条 `ifup` 改动就是为这个。

5G 固定在信道 36 + HE80（5150–5250，免 DFS），所以没有雷达检测那 60 秒。如果实测超过一分钟还不出现，那是 handover 失败而不是慢，跑一次 `sh /tmp/5g-boot-diag.sh` 看时间线就能定位。

## 界面新增：uHTTPd 端口 与 防火墙 IPv6 外网开关

- **系统 → 管理权 → HTTP(S) Access**：除原有的「Redirect to HTTPS」外，现在有 **HTTP 端口** 与 **HTTPS 端口** 两个输入框。值取自 `uhttpd` 配置的 `listen_http` / `listen_https`（如 `0.0.0.0:80`、`[::]:80`），保存时**保留地址只换端口**，IPv4 与 IPv6 两条监听一起改；列表为空时按 `0.0.0.0:端口` + `[::]:端口` 生成
- **网络 → 防火墙 → 通用设置**：新增 **「允许外网通过 IPv6 访问路由器」** 开关。开启时写入一条名为 `Allow-WAN-IPv6-Router` 的防火墙规则（源 `wan`、`family ipv6`、动作 `ACCEPT`，目的为路由器本身），关闭时删除该规则；默认关闭。规则在 **网络 → 防火墙 → 流量规则** 里也能看到并单独管理
- **网络 → 无线 → 编辑 radio1（5G）→ 常规设置**：新增 **「自动选信道时避开 DFS」** 勾选项（`acs_exclude_dfs`，默认勾选）。勾选后 5G 信道选「自动」时 ACS 只在非 DFS 信道（36–48 / 149–161）里选，不会落到 52–64、100–144 的 DFS 段（DFS 上 mac80211 拒绝扫描，只剩本机）
- **勾选项真实生效**：LuCI 里把该开关设成 `rmempty = false`，保存时无论勾选与否都会把 `1`/`0` 明确写进 UCI（之前勾选状态下保存会把该项从 UCI 里删掉，导致生成的 hostapd 配置退回 `acs_exclude_dfs=0`）；取消勾选即写 `0`，ACS 恢复可选 DFS，完全尊重你的选择。另把 `wifi-scripts` 设备 schema 里 `acs_exclude_dfs` 的默认值改成 `true` 仅作兜底（UCI 没这个项时等同于默认勾选），不覆盖显式的 `0`。

## 本版新增：UPnP / DDNS / Wake-on-LAN

- **服务 → UPnP**：内置 `luci-app-upnp` + `miniupnpd`，可让内网设备自动请求端口映射。默认关闭，按需在页面里开启；**注意 UPnP 会放宽入站、有安全取舍，不需要就保持关闭**
- **服务 → 动态 DNS**：内置 `luci-app-ddns` + `ddns-scripts`，支持常见 DDNS 服务商，把动态公网 IP 绑定到域名。默认无配置，需自己添加账户与域名
- **服务 → Wake on LAN**：内置 `luci-app-wol`，并且**两种唤醒后端都装了**——页面里的「Default WoL program」下拉可切换 **Etherwake** 与 **Wakeonlan**。Etherwake 额外支持指定网卡/广播/密码，Wakeonlan 更轻量但不支持这些选项；按目标设备情况选一个即可

## 下载哪个

| 文件 | 什么时候用 |
|---|---|
| `...rc3000v1-HW-B-squashfs-sysupgrade.bin` | 路由器已经在跑 OpenWrt |
| `...rc3000v1-HW-B-squashfs-factory.ubi` | 路由器还是原厂固件 |

## 刷机

前置条件：**先刷 FlyFish-go 的 U-Boot**。原厂 U-Boot 的网页升级只接受带 H3C 校验头的固件，刷不了这里的文件。

```sh
# 已经在跑 OpenWrt
sysupgrade -n openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-sysupgrade.bin

# 原厂固件 + 第三方 U-Boot
sysupgrade -n -F openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-factory.ubi
```

`-n` 表示不保留旧配置。跨版本升级建议不带配置，刷完重新设一遍。

## 刷完之后

1. 浏览器打开 `http://192.168.10.1`，首次登录没有密码
2. 配 EasyTier：**VPN → EasyTier**，打开开关，填网络名和密钥，保存并应用
3. 看组网状态：同一页的「连接信息」，对端、路由、连接器都在那里
4. 测 OAF（本版重点）：**服务 → OAF行为管理**，按上面「OAF 验证版：请这样测」一节加规则实测，并把结果告诉我

## 校验

```
@SHA256SUMS@
```

## 构建信息

```
@BUILD_INFO@
```
