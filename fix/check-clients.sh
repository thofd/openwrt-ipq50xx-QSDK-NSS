#!/bin/sh
# 用法: fix/check-clients.sh <files/www/.../include/12_pzl8_clients.js>
#
# 守住"在线客户端"卡片的四件事：
#   1. 频段判定必须走 UCI 静态映射（uci.get wifi-iface.device -> wifi-device.band），
#      不能退回按 ubus radio / phy 名分组——那正是 phy 交换时"5G 显示 2.4G"的根因。
#   2. 必须汇总 DHCP 租约 + 邻居表（静态 IP 终端）+ assoclist（标频段/信号）
#      + host hints（主机名/IP 补充）。
#   3. 未命中无线关联的客户端（含静态 IP 终端）必须标为"有线"。
#   4. 必须调用自有 rpcd 的 luci.pzl8.neighbors 读内核邻居表。
# 只检查源码结构，不打印任何客户端数据。
set -eu

f=${1:?用法: fix/check-clients.sh <12_pzl8_clients.js> [luci.pzl8 rpcd 脚本] [ACL json]}
[ -f "$f" ] || { echo "::error::找不到在线客户端卡片：$f"; exit 1; }

bad=0

check_has() {
	grep -q "$1" "$f" || { echo "::error::在线客户端卡片缺少：$2"; bad=1; }
}

# 静态频段映射：wifi-iface.<sid>.device 与 wifi-device.band 两条 UCI 读取
check_has "uci.get('wireless', sid, 'device')" "读取 wifi-iface 的 device"
check_has "uci.get('wireless', device, 'band')" "读取 wifi-device 的 band"

# 在线数据来源：DHCP 租约 + 邻居表（静态 IP）+ assoclist（频段/信号）+ host hints
check_has "getDHCPLeases" "获取 DHCP 客户端租约"
check_has "macaddr" "读取租约的 MAC 地址"
check_has "callNeighbors" "调用邻居表 rpcd 方法（静态 IP 终端）"
check_has "method: 'neighbors'" "邻居表方法名"
check_has "getWifiNetworks" "获取 wifi 网络列表"
check_has "getAssocList" "获取各 SSID 的无线关联客户端"
check_has "getHostHints" "获取主机名/IP 补充"

# 频段标签必须区分 2.4G、5G，并给未命中无线关联的客户端标"有线"
check_has "'2g'" "2G 频段判定"
check_has "'5g'" "5G 频段判定"
check_has "'2.4G'" "2.4G 显示标签"
check_has "'5G'" "5G 显示标签"
check_has "'wired'" "有线客户端标记"
check_has "有线" "有线客户端显示标签"

# 概览页靠 include/ 目录自动加载，文件名必须落在 10~15 之间（排在硬件卡片前）
name=$(basename "$f")
case "$name" in
	1[0-4]_*.js) echo "  在线客户端卡片文件名排序正确：$name" ;;
	*) echo "::error::文件名 $name 排序不在 10-14 之间，概览页加载顺序可能不对"; bad=1 ;;
esac

# 静态 IP 终端靠自有 rpcd 的邻居表方法；若传入路径则校验其实现与 ACL。
rpcd=${2:-}
acl=${3:-}
if [ -n "$rpcd" ]; then
	[ -f "$rpcd" ] || { echo "::error::找不到 rpcd 脚本：$rpcd"; bad=1; }
	if [ -f "$rpcd" ]; then
		grep -q '/proc/net/arp' "$rpcd" || { echo "::error::rpcd 未读 /proc/net/arp（静态 IP 终端来源）"; bad=1; }
		grep -q 'neighbors)' "$rpcd" || { echo "::error::rpcd 未实现 neighbors 方法"; bad=1; }
		# rpcd 只把顶层 JSON 对象转成 ubus 回复，裸数组会让整次调用
		# INVALID_ARGUMENT；前端 resolveDefault 再把它当成"没有邻居"吞掉，
		# 静态 IP 有线设备就一个都进不来。
		grep -q '{"neighbors":\[' "$rpcd" ||
			{ echo "::error::rpcd 的 neighbors 必须回 {\"neighbors\":[...]}，裸数组 rpcd 不收"; bad=1; }
		# 前端读 .neighbors，顺带兼容裸数组
		grep -q 'pzl8Neighbors' "$f" ||
			{ echo "::error::卡片没有解析 neighbors 的 {\"neighbors\":[...]} 包装"; bad=1; }
	fi
fi
if [ -n "$acl" ]; then
	[ -f "$acl" ] || { echo "::error::找不到 ACL：$acl"; bad=1; }
	if [ -f "$acl" ]; then
		grep -q 'neighbors' "$acl" || { echo "::error::ACL 未放行 neighbors 方法，前端会调用失败"; bad=1; }
	fi
fi

[ "$bad" -eq 0 ] || exit 1

# render() 必须是同步的。概览页只 await load()，render() 的返回值被 dom.content()
# 原样塞进 DOM；返回 Promise 的话卡片里就只有一句 "[object Promise]"，
# 表格一次也不会出现——这正是修改前那张空白的成因。
if sed -n '/^[[:space:]]*render: function/,$p' "$f" | grep -q "Promise"; then
	echo "::error::render() 里出现了 Promise：概览页不会等它，卡片会显示 [object Promise]"
	exit 1
fi

echo "  在线客户端卡片校验通过：UCI 静态频段映射 + DHCP + 邻居表静态 IP + assoclist + host hints"
echo "  render() 同步，异步数据都在 load() 里取"
