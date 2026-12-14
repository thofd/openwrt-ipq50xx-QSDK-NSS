#!/bin/sh
# 用法: fix/check-memory.sh <openwrt 树根>
#
# 守住概览页内存卡片的交换区那一行：必须按"已用"画。
# 上游画的是"空闲交换区"+ free/total，而这表里其它行的进度条读的都是占用率，
# 于是 zram 上一块从没写过的交换区（本机 85 MiB / 173 MB MemTotal）显示成一条
# 塞满的条加 (100%)，看着像交换区被用光了。
#
# 改动本体是 openwrt/feeds/luci/modules/luci-mod-status/patches/002-*.patch，
# 由 quilt 在 prepare 阶段才打进包源码，所以这里做的是"预演"：拿补丁对着
# 当前的上游文件 patch --dry-run 一次，不写任何文件。上游哪天改了
# 20_memory.js，补丁打不上，这里立刻红，而不是等四十分钟后在 make 里才炸。
set -eu

OW=${1:?用法: fix/check-memory.sh <openwrt 树根>}
pkg="$OW/feeds/luci/modules/luci-mod-status"
f="$pkg/htdocs/luci-static/resources/view/status/include/20_memory.js"
p="$pkg/patches/002-luci-status-draw-swap-as-used.patch"

[ -d "$pkg" ] || { echo "::error::luci-mod-status 没装进树里：$pkg"; exit 1; }
[ -f "$f" ]   || { echo "::error::找不到内存卡片：$f"; exit 1; }

if [ ! -f "$p" ]; then
	echo "::error::内存卡片补丁不在包里：$p"
	echo "         setup.sh 会把 openwrt/feeds/ 下的补丁拷进去，先确认那份文件还在"
	exit 1
fi

# 预演：不写文件，只回答问题"打得上吗"
if ! out=$(patch -p1 --dry-run --forward -d "$pkg" < "$p" 2>&1); then
	echo "$out"

	# "已打过"也会返回非 0，那是 setup.sh 拷重了，不是上游变了
	if echo "$out" | grep -qi "Reversed (or previously applied)"; then
		echo "::error::002 补丁已经被打过了，setup.sh 重复拷贝了？"
	else
		echo "::error::002 补丁打不上，上游 20_memory.js 变了，重新对一次 diff"
	fi
	exit 1
fi

# "已打过"时 patch --dry-run 有时也返回 0，别把它当成打得上
if echo "$out" | grep -qi "Reversed (or previously applied)"; then
	echo "$out"
	echo "::error::002 补丁已经被打过了，setup.sh 重复拷贝了？"
	exit 1
fi

# 补丁内容本身：交换区按已用画
if ! grep -q "fields.push(_('SWAP')" "$p"; then
	echo "::error::002 补丁里没有按已用画交换区的改动"
	exit 1
fi

echo "  内存卡片交换区按已用显示（空闲时 0 %，空进度条）"
