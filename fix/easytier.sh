#!/usr/bin/env bash
# 用法: fix/easytier.sh <openwrt 目录>
#
# 拉 luci-app-easytier、确认版本与发布资产存在、取 UPX（固定版本 + 校验和），
# 然后打 fix/patches/easytier/*.patch：Makefile 里加 `upx -d` 把 core 解包，
# 启动脚本与默认配置按 fix/README.md 记的那几处改。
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
curl -fsSL --connect-timeout 10 --max-time 60 -o /dev/null \
    -w 'asset check: %{http_code}\n' \
    "https://github.com/EasyTier/EasyTier/releases/download/v${ver}/easytier-linux-aarch64-v${ver}.zip" ||
    { echo "::error::v${ver} 没有 easytier-linux-aarch64 资产"; exit 1; }

{
  echo "EASYTIER_COMMIT=$commit"
  echo "EASYTIER_VER=$ver"
} >> "$GITHUB_ENV"

# UPX 打包态启动即把 18.8 MB 解压进不可回收的匿名内存；解包只多 1.69 MB 闪存。
# 打包它的 UPX 必须和解包它的 UPX 认识同一格式，所以版本与校验和都钉死。
UPX_VER=4.2.4
UPX_SHA=75cab4e57ab72fb4585ee45ff36388d280c7afd72aa03e8d4b9c3cbddb474193
curl -fsSL --connect-timeout 10 --max-time 120 -o "$RUNNER_TEMP/upx.txz" \
    "https://github.com/upx/upx/releases/download/v${UPX_VER}/upx-${UPX_VER}-amd64_linux.tar.xz"
echo "${UPX_SHA}  $RUNNER_TEMP/upx.txz" | sha256sum -c -
tar -xJf "$RUNNER_TEMP/upx.txz" -C "$RUNNER_TEMP"
echo "$RUNNER_TEMP/upx-${UPX_VER}-amd64_linux" >> "$GITHUB_PATH"
"$RUNNER_TEMP/upx-${UPX_VER}-amd64_linux/upx" --version | head -2

bash "$here/apply.sh" "$tree" easytier

init=$pkg/luci-app-easytier/root/etc/init.d/easytier
bash -n "$init"
echo '  ok   init 脚本语法通过'
grep -n "option mtu\|option multi_thread" \
    "$pkg/luci-app-easytier/root/etc/config/easytier"
