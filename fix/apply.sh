#!/usr/bin/env bash
# 用法: fix/apply.sh <openwrt 目录> <阶段>
#
# 把 fix/patches/<阶段>/*.patch 依次打进 openwrt 树（-p1），
# 然后按同目录的 expect.txt 逐条核对关键行是否真的落进去了。
# 补丁打不上、或关键行不在，都直接 exit 1，不留"看起来成功"的可能。
set -euo pipefail

tree=${1:?用法: fix/apply.sh <openwrt 目录> <阶段>}
stage=${2:?用法: fix/apply.sh <openwrt 目录> <阶段>}
here=$(cd "$(dirname "$0")" && pwd)
dir=$here/patches/$stage
[ -d "$dir" ] || { echo "::error::没有 patches/$stage 这个阶段"; exit 1; }

for patch_file in "$dir"/*.patch; do
  name=$(basename "$patch_file")
  out=$(mktemp)
  printf '  打补丁 %-26s' "$name"
  if ! patch -p1 -d "$tree" < "$patch_file" > "$out" 2>&1; then
    cat "$out"
    rm -f "$out"
    echo "::error::$name 打不上，上游文件可能变了"
    exit 1
  fi
  rm -f "$out"
  echo ' ok'
done

# expect.txt 每行 "文件|必须出现的文字"，# 开头与空行跳过
[ -f "$dir/expect.txt" ] || exit 0
while IFS='|' read -r rel needle; do
  case "$rel" in ''|\#*) continue ;; esac
  if grep -qF -- "$needle" "$tree/$rel"; then
    echo "  ok   $(basename "$rel"): $needle"
  else
    echo "::error::$rel 里找不到 [$needle]，补丁没生效"
    exit 1
  fi
done < "$dir/expect.txt"
