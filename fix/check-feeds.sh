#!/usr/bin/env bash
# 校验 openwrt 生成的 apk 软件源列表：不能有 404 死源 pzl8，
# 必须有官方 base/packages/luci（否则固件里在线 apk add 用不了）。
# 用法: fix/check-feeds.sh <openwrt 目录>
set -euo pipefail

tree=${1:?用法: fix/check-feeds.sh <openwrt 目录>}
feeds=''
if [ -d "$tree/build_dir" ]; then
    feeds=$(find "$tree/build_dir" -path '*/root-*/etc/apk/repositories.d/distfeeds.list' 2>/dev/null | head -1 || true)
fi

# 构建早期还没有生成 distfeeds.list，则从 .config 的 FEED 开关推断。
if [ -z "$feeds" ] || [ ! -f "$feeds" ]; then
    cfg="$tree/.config"
    echo "  distfeeds.list 尚未生成，按 .config 的 FEED 开关校验"
    # kconfig 后写覆盖先写：取每个符号的最后一个有效赋值判断生效值。
    # =y 和 "# ... is not set" 都算对这个符号的一次赋值。
    eff() { grep -E "^(# )?${1}(=y| is not set)$" "$cfg" | tail -1 || true; }
    [ "$(eff CONFIG_FEED_packages)" = 'CONFIG_FEED_packages=y' ] ||
        { echo "::error::FEED packages 未开: $(eff CONFIG_FEED_packages)"; exit 1; }
    [ "$(eff CONFIG_FEED_luci)" = 'CONFIG_FEED_luci=y' ] ||
        { echo "::error::FEED luci 未开: $(eff CONFIG_FEED_luci)"; exit 1; }
    # pzl8 只接受"明确关闭"，开着或缺失（默认 y）都会生成死源。
    [ "$(eff CONFIG_FEED_pzl8)" = '# CONFIG_FEED_pzl8 is not set' ] ||
        { echo "::error::FEED pzl8 未明确关闭（会生成 404 死源）: $(eff CONFIG_FEED_pzl8)"; exit 1; }
    echo "  软件源开关校验通过：packages/luci 开、pzl8 明确关闭"
    exit 0
fi

echo "  校验 $feeds"
if grep -q 'aarch64_cortex-a53/pzl8' "$feeds"; then
    echo "::error::distfeeds.list 里还有 404 死源 pzl8"
    exit 1
fi
for repo in '/base/packages.adb' '/packages/packages.adb' '/luci/packages.adb'; do
    grep -qF "$repo" "$feeds" || { echo "::error::distfeeds.list 缺源 $repo"; exit 1; }
done
echo "  软件源校验通过：无 pzl8 死源，base/packages/luci 齐全"
