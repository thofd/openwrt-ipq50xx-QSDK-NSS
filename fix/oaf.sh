#!/usr/bin/env bash
# 用法: fix/oaf.sh <openwrt 目录>
#
# 把 OpenAppFilter 源码接进构建树，用同一轮内核编译 kmod-oaf —— 这是唯一能
# 绕开"官方预编译 kmod 与本 fork vermagic 不匹配"的办法（在线 apk add 必然
# 失败：kmod-oaf 要求 kernel=...175dffd3..., 本固件是 ...5914092a...）。
#
# 接法照官方 README：整个仓库 clone 到 package/OpenAppFilter，三个子包
# （oaf / open-app-filter / luci-app-oaf）由 OpenWrt 递归扫描自动发现。
# 只要选中 luci-app-oaf，它会通过 LUCI_DEPENDS (+appfilter +kmod-oaf) 把
# 另外两个一起带上——这也是官方"echo CONFIG_PACKAGE_luci-app-oaf=y 即可"
# 的原理。不要拆分到 feeds/luci/applications/：那需要 feed 索引重新生成，
# 否则 CONFIG_PACKAGE_luci-app-oaf 符号根本不存在（本次踩过的坑）。
#
# 验证版：保留上游默认配置（appfilter/macfilter/tcp_rst/record 全为 1），
# 即刷机后 OAF 直接开启，用来实测"DPI 能否拦住被 NSS 加速的流量"。
# 需要环境变量 OAF_REPO（见 build.yml）。
set -euo pipefail

tree=${1:?用法: fix/oaf.sh <openwrt 目录>}
here=$(cd "$(dirname "$0")" && pwd)
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT

git clone --depth 1 "$OAF_REPO" "$src/oaf-src"
commit=$(git -C "$src/oaf-src" rev-parse --short HEAD)
git -C "$src/oaf-src" --no-pager log -1 --format='oaf %h  %ci  %s'

for d in oaf open-app-filter luci-app-oaf; do
    [ -f "$src/oaf-src/$d/Makefile" ] ||
        { echo "::error::OAF 源码缺 $d/Makefile"; exit 1; }
done

# 照官方：整体放到 package/OpenAppFilter（一个包目录，内含三个子包）。
# luci-app-oaf 的 Makefile include $(TOPDIR)/feeds/luci/luci.mk —— luci feed
# 已在 setup.sh 里 install 过，feeds/luci/luci.mk 存在，无需动 feed 索引。
mkdir -p "$tree/package"
rm -rf "$tree/package/OpenAppFilter"
cp -a "$src/oaf-src" "$tree/package/OpenAppFilter"

# 校验默认配置确实是"开启"——验证版就是要 OAF 装上即生效。
cfg="$tree/package/OpenAppFilter/open-app-filter/files/fwx.config"
for line in "option enable 1" "option tcp_rst '1'"; do
    grep -qF "$line" "$cfg" || { echo "::error::OAF 默认配置不含 '$line'（验证版需默认开启）"; exit 1; }
done
grep -q '^config appfilter appfilter' "$cfg" || { echo "::error::fwx.config 结构异常"; exit 1; }
echo '  OAF 默认开启（验证版）：appfilter/macfilter/record/tcp_rst 均为上游默认 1'

# 校验三个包的 Makefile 都能被 OpenWrt 识别（防止源码结构变化静默漏包）。
for d in oaf open-app-filter luci-app-oaf; do
    grep -q 'include $(TOPDIR)/rules.mk' "$tree/package/OpenAppFilter/$d/Makefile" ||
        { echo "::error::$d/Makefile 不是合法 OpenWrt 包"; exit 1; }
done
echo '  OAF 三个子包结构校验通过'

{
    echo "OAF_COMMIT=$commit"
} >> "$GITHUB_ENV"

echo "  OAF 源码接入完成：$commit"
