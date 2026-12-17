#!/usr/bin/env bash
# 用法: fix/easytier.sh <openwrt 目录>
#
# 拉 luci-app-easytier、确认版本与发布资产存在（完整版取 cli / easytier-mini
# 取精简 core），放入 core 兼容层 wrapper，然后打 fix/patches/easytier/*.patch。
# mini 未加 UPX 壳，故不再需要 UPX 解包。
# 需要环境变量 EASYTIER_REPO（见 build.yml 该步骤的 env）。
set -euo pipefail

tree=${1:?用法: fix/easytier.sh <openwrt 目录>}
here=$(cd "$(dirname "$0")" && pwd)
pkg=$tree/package/luci-app-easytier

git clone --depth 1 "$EASYTIER_REPO" "$pkg"
commit=$(git -C "$pkg" rev-parse --short HEAD)
git -C "$pkg" --no-pager log -1 --format='easytier %h  %ci  %s'

ver=$(sed -n 's/^EASYTIER_VERSION=//p' "$pkg/version.mk")
[ -n "$ver" ] || { echo "::error::version.mk carries no EASYTIER_VERSION"; exit 1; }

# 两个资产都要存在：完整版（取 easytier-cli）+ easytier-mini（取精简 core）
curl -fsSL --connect-timeout 10 --max-time 60 -o /dev/null \
    -w 'full asset check: %{http_code}\n' \
    "https://github.com/EasyTier/EasyTier/releases/download/v${ver}/easytier-linux-aarch64-v${ver}.zip" ||
    { echo "::error::v${ver} 没有 easytier-linux-aarch64 资产"; exit 1; }
curl -fsSL --connect-timeout 10 --max-time 60 -o /dev/null \
    -w 'mini asset check: %{http_code}\n' \
    "https://github.com/EasyTier/easytier-mini/releases/download/v${ver}/easytier-mini-linux-aarch64-v${ver}.zip" ||
    { echo "::error::easytier-mini v${ver} 没有 aarch64 资产"; exit 1; }

{
  echo "EASYTIER_COMMIT=$commit"
  echo "EASYTIER_VER=$ver"
  echo "EASYTIER_CORE=mini"
} >> "$GITHUB_ENV"

# core 兼容层：init 传来的 flag 由它翻译成 mini 接受的 TOML。
mkdir -p "$pkg/easytier/files"
cp "$here/patches/easytier/easytier-mini-wrapper.sh" "$pkg/easytier/files/easytier-core.wrapper"
chmod 0755 "$pkg/easytier/files/easytier-core.wrapper"
sh -n "$pkg/easytier/files/easytier-core.wrapper"
echo '  ok   兼容层 wrapper 语法通过'

bash "$here/apply.sh" "$tree" easytier

init=$pkg/luci-app-easytier/root/etc/init.d/easytier
bash -n "$init"
echo '  ok   init 脚本语法通过'
grep -n "option mtu\|option multi_thread" \
    "$pkg/luci-app-easytier/root/etc/config/easytier"
