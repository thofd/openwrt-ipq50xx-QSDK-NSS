#!/usr/bin/env bash
# 用法: fix/config.sh <openwrt 目录> <名字>
#
# 把 fix/config/<名字>.extra 追加到 .config 末尾（kconfig 从上往下读，
# 后面的赋值覆盖种子里的值），跑一次 defconfig，再逐条核对 <名字>.expect。
set -euo pipefail

tree=${1:?用法: fix/config.sh <openwrt 目录> <名字>}
name=${2:?用法: fix/config.sh <openwrt 目录> <名字>}
here=$(cd "$(dirname "$0")" && pwd)
extra=$here/config/$name.extra
expect=$here/config/$name.expect
[ -f "$extra" ] || { echo "::error::没有 config/$name.extra"; exit 1; }
[ -f "$tree/.config" ] || { echo "::error::$tree 还没有 .config"; exit 1; }

cat "$extra" >> "$tree/.config"
( cd "$tree" && make defconfig )

while IFS= read -r line; do
  [ -n "$line" ] || continue
  # 注释行（含 kconfig 的 "# CONFIG_X is not set" 除外）只是说明，不是校验项。
  # 只有 "# xxx is not set" 这种才是真正的期望值，其余 # 开头跳过。
  case "$line" in
    '# '*) case "$line" in *' is not set') ;; *) continue ;; esac ;;
    '#'*) continue ;;
  esac
  if grep -qxF -- "$line" "$tree/.config"; then
    echo "  生效 $line"
  else
    echo "::error::$line 未生效"
    grep -E 'CCACHE|SQUASHFS_BLOCK|TARGET_PROFILE|EASYTIER|kmod-tun|PCI' "$tree/.config" || true
    exit 1
  fi
done < "$expect"
