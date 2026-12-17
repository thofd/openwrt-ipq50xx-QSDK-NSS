#!/bin/sh
# 用法: fix/check-webui.sh <openwrt 树根>
#
# 守住两处 LuCI 界面改动（都是 feeds/luci 包的 quilt 补丁，prepare 阶段才进
# 包源码，所以这里先在上游文件副本上预演一遍，不写原文件）：
#   1) luci-mod-system   系统 → 管理权 → HTTP(S) Access：加 HTTP/HTTPS 端口设置
#   2) luci-app-firewall 网络 → 防火墙 → 通用设置：加“允许外网通过 IPv6 访问
#      路由器”开关。它的基准是 SONiC 001-add-fullcone-options.patch 打过的
#      zones.js，所以按补丁编号顺序 001 → 002 依次打。
#   3) luci-mod-network  无线设备设置页：加“自动选信道时避开 DFS”勾选项
#      （acs_exclude_dfs，默认勾选）
# 上游文件变了 / 补丁丢了 / 顺序不对，这里立刻红，而不是等四十分钟后在 make 里炸。
set -eu

OW=${1:?用法: fix/check-webui.sh <openwrt 树根>}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# ---------- 1. luci-mod-system: uHTTPd 端口设置 ----------
ms="$OW/feeds/luci/modules/luci-mod-system"
ms_rel="htdocs/luci-static/resources/view/system/uhttpd.js"
ms_p="$ms/patches/001-uhttpd-expose-http-https-ports.patch"
[ -f "$ms/$ms_rel" ] || { echo "::error::找不到 uHTTPd 页面：$ms/$ms_rel"; exit 1; }
[ -f "$ms_p" ] || { echo "::error::uHTTPd 端口补丁不在包里：$ms_p"; exit 1; }

mkdir -p "$tmp/ms/htdocs/luci-static/resources/view/system"
cp "$ms/$ms_rel" "$tmp/ms/$ms_rel"
if ! patch -p1 --fuzz=0 -d "$tmp/ms" < "$ms_p" >/dev/null 2>&1; then
    echo "::error::uHTTPd 端口补丁打不上，上游 uhttpd.js 变了，重新对一次 diff"
    exit 1
fi
for needle in 'http_port' 'https_port' "listen_http" "listen_https" "form.Value"; do
    grep -qF -- "$needle" "$tmp/ms/$ms_rel" ||
        { echo "::error::uHTTPd 端口补丁缺 [$needle]"; exit 1; }
done
echo "  管理权→HTTP(S) Access：HTTP/HTTPS 端口设置补丁预演通过"

# ---------- 2. luci-app-firewall: 允许外网通过 IPv6 访问路由器 ----------
fw="$OW/feeds/luci/applications/luci-app-firewall"
fw_rel="htdocs/luci-static/resources/view/firewall/zones.js"
[ -f "$fw/$fw_rel" ] || { echo "::error::找不到防火墙页面：$fw/$fw_rel"; exit 1; }
[ -f "$fw/patches/002-allow-wan-ipv6-router-access.patch" ] ||
    { echo "::error::IPv6 开关补丁不在包里：$fw/patches/"; exit 1; }
# 001 是 SONiC fullcone 的补丁（SONiC 步骤复制进来的），002 的基准是它打过之后的文件
[ -f "$fw/patches/001-add-fullcone-options.patch" ] ||
    { echo "::error::缺 SONiC 001-add-fullcone-options.patch（002 的基准）"; exit 1; }

mkdir -p "$tmp/fw/htdocs/luci-static/resources/view/firewall"
cp "$fw/$fw_rel" "$tmp/fw/$fw_rel"
for p in "$fw"/patches/*.patch; do
    if ! patch -p1 --fuzz=0 -d "$tmp/fw" < "$p" >/dev/null 2>&1; then
        echo "::error::防火墙补丁打不上：$(basename "$p")（检查编号顺序与上下文）"
        exit 1
    fi
done
for needle in 'allow_wan_ipv6' 'wan_ipv6_router_access' 'Allow-WAN-IPv6-Router' \
              '允许外网通过 IPv6 访问路由器' "family', 'ipv6"; do
    grep -qF -- "$needle" "$tmp/fw/$fw_rel" ||
        { echo "::error::IPv6 开关补丁缺 [$needle]"; exit 1; }
done
echo "  防火墙→通用设置：允许外网通过 IPv6 访问路由器 开关补丁预演通过"

# ---------- 3. luci-mod-network: 自动选信道时避开 DFS 勾选项 ----------
mn="$OW/feeds/luci/modules/luci-mod-network"
mn_rel="htdocs/luci-static/resources/view/network/wireless.js"
mn_p="$mn/patches/001-wireless-acs-exclude-dfs-option.patch"
[ -f "$mn/$mn_rel" ] || { echo "::error::找不到无线页面：$mn/$mn_rel"; exit 1; }
[ -f "$mn_p" ] || { echo "::error::无线页面 acs_exclude_dfs 补丁不在包里：$mn_p"; exit 1; }

mkdir -p "$tmp/mn/htdocs/luci-static/resources/view/network"
cp "$mn/$mn_rel" "$tmp/mn/$mn_rel"
if ! patch -p1 --fuzz=0 -d "$tmp/mn" < "$mn_p" >/dev/null 2>&1; then
    echo "::error::acs_exclude_dfs 补丁打不上，上游 wireless.js 变了，重新对一次 diff"
    exit 1
fi
for needle in 'acs_exclude_dfs' "'_freq': '5g'" 'form.Flag' "o.default = '1'" \
              'o.rmempty = false'; do
    grep -qF -- "$needle" "$tmp/mn/$mn_rel" ||
        { echo "::error::acs_exclude_dfs 补丁缺 [$needle]"; exit 1; }
done
echo "  无线设备页：自动选信道时避开 DFS 勾选项 补丁预演通过"
