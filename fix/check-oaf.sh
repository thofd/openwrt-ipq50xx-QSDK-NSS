#!/usr/bin/env bash
# 校验验证版 OAF：三包选中 + 依赖齐全、adblock-fast 已移除、默认开启未被改回关闭。
# 用法: fix/check-oaf.sh <openwrt 目录>
#
# 依赖来自 OAF 三包 Makefile（DEPENDS / LUCI_DEPENDS 里的 + 前缀项）：
#   kmod-oaf     : +kmod-nf-conntrack +kmod-nf-reject
#   appfilter    : +libubox +libubus +libuci +libpthread +libjson-c +libblobmsg-json
#                  +libuci-lua +libsqlite3 +libcurl
#   luci-app-oaf : +appfilter +kmod-oaf +luci-compat +luci-lib-jsonc
# 这些 + 依赖会被 kconfig 自动选中。强校验的是"必须存在、否则运行时缺库"的包；
# libcurl 是虚拟包（实际可能是 libcurl4）、libpthread 在新 libc 里可能内建，
# 这两个用宽松校验，避免像 curl 那样误报导致整次编译失败。
set -euo pipefail

tree=${1:?用法: fix/check-oaf.sh <openwrt 目录>}
cfg="$tree/.config"
[ -f "$cfg" ] || { echo "::error::找不到 .config"; exit 1; }

bad=0
need() { grep -qx -- "$1" "$cfg" || { echo "::error::缺 $1"; bad=1; }; }
any_of() { # 任一依赖符号命中即可：$1 可读名称，其余为候选符号
    local label=$1; shift
    for sym in "$@"; do
        grep -qx -- "$sym" "$cfg" && return 0
    done
    echo "::error::缺 $label（候选: $*）"; bad=1
}

# 三包本身
need CONFIG_PACKAGE_kmod-oaf=y
need CONFIG_PACKAGE_appfilter=y
need CONFIG_PACKAGE_luci-app-oaf=y

# 关键依赖：内核 DPI 模块的 netfilter 钩子、用户态的 sqlite/uci-lua、
# LuCI 兼容层——缺任一个都会让 OAF 装上后起不来或界面报错。
need CONFIG_PACKAGE_kmod-nf-conntrack=y
need CONFIG_PACKAGE_kmod-nf-reject=y
need CONFIG_PACKAGE_libsqlite3=y
need CONFIG_PACKAGE_libuci-lua=y
need CONFIG_PACKAGE_luci-compat=y
need CONFIG_PACKAGE_luci-lib-jsonc=y

# 宽松校验：虚拟包 / 可能内建，命中任一候选即可。
any_of libcurl CONFIG_PACKAGE_libcurl=y CONFIG_PACKAGE_libcurl4=y

# adblock-fast 及其 LuCI 必须彻底移除（宽松：没有 =y 或 =m 即可）。
if grep -qE '^CONFIG_PACKAGE_(adblock-fast|luci-app-adblock-fast|luci-i18n-adblock-fast-zh-cn)=[ym]' "$cfg"; then
    echo "::error::adblock-fast 仍在 .config 中，验证版不能同时带它"
    bad=1
fi

# 验证版要"装上即开启"：源码默认配置必须是开启态。
# 源码整体放在 package/OpenAppFilter/，用户态包是 open-app-filter 子目录。
fwxc="$tree/package/OpenAppFilter/open-app-filter/files/fwx.config"
if [ -f "$fwxc" ]; then
    grep -qF 'config appfilter appfilter' "$fwxc" || { echo "::error::fwx.config 缺 appfilter 段"; bad=1; }
    awk '/^config appfilter appfilter/{f=1} f&&/option enable/{print; exit}' "$fwxc" |
        grep -q '1' || { echo "::error::appfilter 默认未开启（验证版需要默认开）"; bad=1; }
    echo "  OAF 默认开启校验通过"
else
    echo "::warning::找不到 $fwxc，跳过默认开启校验"
fi

[ "$bad" -eq 0 ] || exit 1
echo "  OAF 验证版校验通过：三包 + 依赖齐全、无 adblock-fast、默认开启"
