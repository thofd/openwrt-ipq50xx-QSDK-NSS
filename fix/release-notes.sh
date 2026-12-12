#!/usr/bin/env bash
# 用法: fix/release-notes.sh <firmware 目录> [输出文件]
#
# 把 fix/release-notes.md 里的占位符替换掉，生成 release-notes.md：
#   @OPENWRT_REF@  OpenWrt 版本号
#   @SHA256SUMS@   校验文件内容（先剔除 .manifest 行，产物里没有 manifest）
#   @BUILD_INFO@   build-info.txt 内容
set -euo pipefail

fw=${1:?用法: fix/release-notes.sh <firmware 目录> [输出文件]}
out=${2:-release-notes.md}
here=$(cd "$(dirname "$0")" && pwd)

python3 - "$here/release-notes.md" "$out" "$fw" <<'PY'
import os
import sys

tpl, out, fw = sys.argv[1], sys.argv[2], sys.argv[3]


def read(path):
    try:
        with open(path, encoding='utf-8') as fh:
            return fh.read().rstrip('\n')
    except OSError:
        return '(none)'


with open(tpl, encoding='utf-8') as fh:
    body = fh.read()
body = body.replace('@OPENWRT_REF@', os.environ.get('OPENWRT_REF', '?'))
body = body.replace('@SHA256SUMS@', read(os.path.join(fw, 'sha256sums')))
body = body.replace('@BUILD_INFO@', read('build-info.txt'))

with open(out, 'w', encoding='utf-8', newline='\n') as fh:
    fh.write(body)
print('release-notes: %d bytes' % len(body))
PY

cat "$out"
