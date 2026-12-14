#!/bin/sh
# 用法: fix/check-clients.sh <files/www/.../include/12_pzl8_clients.js>
#
# 守住"在线客户端"卡片的三件事：
#   1. 频段判定必须走 UCI 静态映射（uci.get wifi-iface.device -> wifi-device.band），
#      不能退回按 ubus radio / phy 名分组——那正是 phy 交换时"5G 显示 2.4G"的根因。
#   2. 必须汇总 DHCP 租约（全部有线 + 无线客户端）+ assoclist（标频段/信号）
#      + host hints（主机名/IP 补充）。
#   3. 未命中无线关联的客户端必须标为"有线"。
# 只检查源码结构，不打印任何客户端数据。
set -eu

f=${1:?用法: fix/check-clients.sh <12_pzl8_clients.js>}
[ -f "$f" ] || { echo "::error::找不到在线客户端卡片：$f"; exit 1; }

bad=0

check_has() {
	grep -q "$1" "$f" || { echo "::error::在线客户端卡片缺少：$2"; bad=1; }
}

# 静态频段映射：wifi-iface.<sid>.device 与 wifi-device.band 两条 UCI 读取
check_has "uci.get('wireless', sid, 'device')" "读取 wifi-iface 的 device"
check_has "uci.get('wireless', device, 'band')" "读取 wifi-device 的 band"

# 在线数据来源：DHCP 租约（全部有线+无线）+ assoclist（频段/信号）+ host hints（主机名/IP）
check_has "getDHCPLeases" "获取全部 DHCP 客户端租约（含有线）"
check_has "macaddr" "读取租约的 MAC 地址"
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

[ "$bad" -eq 0 ] || exit 1
echo "  在线客户端卡片校验通过：UCI 静态频段映射 + DHCP 全部客户端 + assoclist + host hints"
