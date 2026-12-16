#!/usr/bin/env bash
# 校验验证版 OAF：三包选中、adblock-fast 已移除、默认开启未被改回关闭。
# 用法: fix/check-oaf.sh <openwrt 目录>
set -euo pipefail

tree=${1:?用法: fix/check-oaf.sh <openwrt 目录>}
cfg="$tree/.config"
[ -f "$cfg" ] || { echo "::error::找不到 .config"; exit 1; }

bad=0
need() { grep -qx -- "$1" "$cfg" || { echo "::error::缺 $1"; bad=1; }; }
need CONFIG_PACKAGE_kmod-oaf=y
need CONFIG_PACKAGE_appfilter=y
need CONFIG_PACKAGE_luci-app-oaf=y

# adblock-fast 及其 LuCI 必须彻底移除（宽松：没有 =y 或 =m 即可）。
if grep -qE '^CONFIG_PACKAGE_(adblock-fast|luci-app-adblock-fast|luci-i18n-adblock-fast-zh-cn)=[ym]' "$cfg"; then
    echo "::error::adblock-fast 仍在 .config 中，验证版不能同时带它"
    bad=1
fi

# 验证版要"装上即开启"：源码默认配置必须是开启态。
fwxc="$tree/package/appfilter/files/fwx.config"
if [ -f "$fwxc" ]; then
    grep -qF 'config appfilter appfilter' "$fwxc" || { echo "::error::fwx.config 缺 appfilter 段"; bad=1; }
    awk '/^config appfilter appfilter/{f=1} f&&/option enable/{print; exit}' "$fwxc" |
        grep -q '1' || { echo "::error::appfilter 默认未开启（验证版需要默认开）"; bad=1; }
    echo "  OAF 默认开启校验通过"
else
    echo "::warning::找不到 $fwxc，跳过默认开启校验"
fi

[ "$bad" -eq 0 ] || exit 1
echo "  OAF 验证版校验通过：三包选中、无 adblock-fast、默认开启"
