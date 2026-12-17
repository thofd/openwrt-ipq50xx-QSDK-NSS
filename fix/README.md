# fix —— 构建时对上游代码做的改动

`build.yml` 只负责「什么时候做什么」，具体改什么都在这个目录里，改起来不用碰工作流。

```
fix/
├── apply.sh                     打补丁 + 核对关键行
├── check-5g.sh                  守住出厂 5G 配置：非 DFS 频宽/信道 + 有效国家码
├── check-clients.sh             守住概览页「在线客户端」卡片：UCI 静态频段映射 + 四路数据源
├── check-memory.sh              守住概览页内存卡片的交换区：按「已用」画（预演 002 补丁）
├── check-webui.sh               守住两处 LuCI 界面改动：uHTTPd 端口 + 防火墙 IPv6 外网开关（预演补丁）
├── config.sh                    往 .config 追加选项 + defconfig + 核对
├── easytier.sh                  拉 EasyTier、验版本（完整版 cli + mini core）、放 wrapper、打补丁
├── release-notes.sh             用 release-notes.md 渲染发布说明
├── release-notes.md             发布说明正文（@OPENWRT_REF@ / @SHA256SUMS@ / @BUILD_INFO@ 三个占位符）
├── config/
│   ├── main.extra               → 追加到 .config（squashfs 256K、ccache、UPnP/DDNS/WoL）
│   ├── main.expect              这些行必须出现在 .config 里
│   ├── easytier.extra           → 追加到 .config（kmod-tun、easytier、LuCI、无 web 控制台）
│   └── easytier.expect
└── patches/
    └── easytier/
        ├── 0001-makefile-mini.patch     Makefile：完整版取 cli、mini 取 core、装 wrapper，免 UPX
        ├── easytier-mini-wrapper.sh     core 兼容层：把 LuCI 的 flag 翻译成 mini 的 TOML
        ├── 0002-config-defaults.patch   默认配置：mtu 1400 / 多线程 / smoltcp=0
        ├── 0003-init-timing.patch       启动脚本：NSS 等待、幂等接口、ifup 而不是整份 reload
        └── expect.txt                   打完必须能在文件里找到这些文字
```

补丁的基准是 EasyTier 的 `luci-app-easytier` 上游（`0003` 与 `9c51d3f` 的原文逐字节对应）。
上游一改就可能打不上，这时 `apply.sh` 会打出 `patch` 的原文并 `::error::` 退出，不会静默跳过。

## 为什么是这些改动

| 补丁 | 改了什么 | 为什么 |
|---|---|---|
| 0001 | core 换成 `easytier-mini`，cli 仍取完整版 | mini 是官方精简版（约 4.5 MB，原解包后 18 MB），闪存与常驻内存都降；完整版 zip 只用来取 `easytier-cli` 保住状态页；mini 未加 UPX 壳，故不再需要 UPX 解包 |
| 0001 + wrapper | `/usr/bin/easytier-core` 是 sh 兼容层 | mini 只接受 `-c`/`--config-server`，而 LuCI init 默认传 60+ 个 flag。wrapper 把核心 flag 翻译成等价 TOML（网络名/密钥/IP/DHCP/peer/proxy/listener 等）再 exec mini，config 模式与 -h/-V 直接透传；mini 不支持的高级 flag 跳过并记日志 |
| 0001 | wget 加 `--tries=3 --timeout=120` | 二进制是从 GitHub Releases 拉的，偶发 5xx 会让整次构建白跑 |
| 0002 | `mtu=1400`、`multi_thread=1`、`multi_thread_count=2` | `mtu` 空值时用的是 core 内置的 1380（每个隧道字节多 7% 包数、易撞 PMTU 黑洞）；2.7.0 上游默认开多线程，但这份脚本空值时会显式传 `--multi-thread false`，等于 2 核跑单核 |
| 0003 | 等 `/etc/nss-boot-pending` 消失再动网络 | `nss-offload` 与本脚本同为 `START=99`，原来 5 秒后就重载 network/firewall，正好打断它 25 秒的自检；一旦被判成 LAN 不通就写 `/etc/nss-disabled`，此后整机走 CPU，WiFi 吞吐腰斩 |
| 0003 | `network.EasyTier` 幂等 + 只 `ifup` | 每次开机 delete 再 create 必留 uci changes，随后那次整份 reload 会重建 br-lan，5G 的 BSS 消失再回来 |

## 5G 的两处改动（来自上游 Quens 的实测结论）

上游 `docs/FINDINGS.md` 的记录：5G 在 160 MHz / DFS 信道上下文下 mac80211 拒绝扫描
（`Resource busy`），hostapd 还要跑 62 秒 CAC；降到 HE80 / 36–48 后扫描正常。

- `check-5g.sh` 在构建时断言出厂无线配置是 `HE80 / 36 / CN`，回退就红灯；
- `files/etc/uci-defaults/98-5g-non-dfs` 在刷机或升级后修正**保留下来的旧配置**：
  只在国家码为空/世界域、频宽含 160、信道落在 52–144 时改动，其余（SSID、密钥、
  用户显式设置的国家码）原样保留。

## 已删掉的旧改法（别再加回来）

`DEVICE_PACKAGES` 里的 `-kmod-usb3 -kmod-fs-ext4 -e2fsprogs` 那一串**不起作用**：它摘不掉
`qualcommax` target 的 `DEFAULT_PACKAGES`。20261212_112805 这版把两版镜像解包逐文件比过，
`ext4.ko` / `e2fsck` / `xhci-hcd.ko` 该在的还在（上一版是 manifest 写了 PRESENT 但文件没落盘，
精简成单 profile 后才真的装进去）。要去掉这 0.46 MB，只能改 `target/linux/qualcommax/target.mk`
的 `DEFAULT_PACKAGES`，或者对这四个包写 `# CONFIG_PACKAGE_xxx is not set` 试一次
（有被镜像安装阶段报缺包的风险）。

## 加一个新补丁

1. 在 `patches/<阶段>/` 放 `NNNN-说明.patch`，路径从 openwrt 根算起（`a/target/...`、`b/target/...`，
   `patch -p1` 直接吃）；
2. 要核对的文字写进同目录 `expect.txt`，一行一个 `文件|文字`；
3. 需要新的调用点时，在 `build.yml` 里加一行 `bash fix/apply.sh "$GITHUB_WORKSPACE/openwrt" <阶段>`。
