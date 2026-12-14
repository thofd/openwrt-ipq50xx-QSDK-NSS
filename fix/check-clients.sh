#!/bin/sh
# 用法: fix/check-clients.sh <files/www/.../include/12_pzl8_clients.js>
#
# 守住"在线客户端"卡片的两件事：
#   1. 频段判定必须走 UCI 静态映射（uci.get wifi-iface.device -> wifi-device.band），
#      不能退回按 ubus radio / phy 名分组——那正是 phy 交换时"5G 显示 2.4G"的根因。
#   2. 必须同时汇总 assoclist（在线客户端）与 host hints（主机名/IP）。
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

# 在线数据来源
check_has "getWifiNetworks" "获取 wifi 网络列表"
check_has "getAssocList" "获取各 SSID 的关联客户端"
check_has "getHostHints" "获取主机名/IP"

# 频段标签必须区分 2.4G 与 5G
check_has "'2g'" "2G 频段判定"
check_has "'5g'" "5G 频段判定"
check_has "'2.4G'" "2.4G 显示标签"
check_has "'5G'" "5G 显示标签"

# 概览页靠 include/ 目录自动加载，文件名必须落在 10~15 之间（排在硬件卡片前）
name=$(basename "$f")
case "$name" in
	1[0-4]_*.js) echo "  在线客户端卡片文件名排序正确：$name" ;;
	*) echo "::error::文件名 $name 排序不在 10-14 之间，概览页加载顺序可能不对"; bad=1 ;;
esac

[ "$bad" -eq 0 ] || exit 1
echo "  在线客户端卡片校验通过：UCI 静态频段映射 + assoclist + host hints"
