#!/usr/bin/env bash
# 用法: fix/oaf.sh <openwrt 目录>
#
# 把 OpenAppFilter 源码接进构建树，用同一轮内核编译 kmod-oaf —— 这是唯一能
# 绕开"官方预编译 kmod 与本 fork vermagic 不匹配"的办法（在线 apk add 必然
# 失败：kmod-oaf 要求 kernel=...175dffd3..., 本固件是 ...5914092a...）。
#
# OAF 源码是三个独立子目录，不是标准单包布局：
#   oaf/              -> KernelPackage/oaf（内核 DPI 模块，用 LINUX_DIR 同轮编译）
#   open-app-filter/  -> Package/appfilter（用户态 oafd + 特征库）
#   luci-app-oaf/     -> LuCI 界面
# 复制时把 open-app-filter 改名为 appfilter，与包名一致。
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

# 目标目录：内核包/用户态包放 package/，LuCI 包放 feeds/luci/applications/
# 让它和别的 luci app 一起被 luci.mk 处理（include $(TOPDIR)/feeds/luci/luci.mk）。
mkdir -p "$tree/package" "$tree/feeds/luci/applications"
rm -rf "$tree/package/oaf" "$tree/package/appfilter" "$tree/feeds/luci/applications/luci-app-oaf"
cp -a "$src/oaf-src/oaf" "$tree/package/oaf"
cp -a "$src/oaf-src/open-app-filter" "$tree/package/appfilter"
cp -a "$src/oaf-src/luci-app-oaf" "$tree/feeds/luci/applications/luci-app-oaf"

# 刷新 feed 索引，让 luci-app-oaf 出现在 make menuconfig 里；feeds install -a
# 会把它链接到 package/feeds/luci/。前面 setup.sh 已经 update/install 过，这里
# 只针对新增的包补一次 install，不动其它 feed。
( cd "$tree" && ./scripts/feeds install -a >/dev/null )

# 校验默认配置确实是"开启"——验证版就是要 OAF 装上即生效。
cfg="$tree/package/appfilter/files/fwx.config"
for line in "option enable 1" "option tcp_rst '1'"; do
    grep -qF "$line" "$cfg" || { echo "::error::OAF 默认配置不含 '$line'（验证版需默认开启）"; exit 1; }
done
grep -q '^config appfilter appfilter' "$cfg" || { echo "::error::fwx.config 结构异常"; exit 1; }
echo '  OAF 默认开启（验证版）：appfilter/macfilter/record/tcp_rst 均为上游默认 1'

{
    echo "OAF_COMMIT=$commit"
} >> "$GITHUB_ENV"

echo "  OAF 源码接入完成：$commit"
