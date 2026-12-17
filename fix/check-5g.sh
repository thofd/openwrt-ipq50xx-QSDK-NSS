#!/bin/sh
# 用法: fix/check-5g.sh <files/etc/config/wireless>
#
# 上游 Quens 的结论：5G 在 160 MHz / DFS 信道下 mac80211 会拒绝扫描，LuCI 的
# 信道分析只剩本地 AP，hostapd 还要跑 62 秒 CAC。这里守住出厂配置的三条：
# 非 DFS 频宽、非 DFS 信道、有效国家码。只输出非密钥字段。
set -eu

f=${1:?用法: fix/check-5g.sh <wireless 文件>}
[ -f "$f" ] || { echo "::error::找不到 $f"; exit 1; }

awk -v file="$f" '
  function clean(x) { gsub(/[\047"]/, "", x); return x }
  /^config wifi-device/ { sec = clean($3); next }
  /^config /             { sec = ""; next }
  sec == ""              { next }
  {
    if ($1 == "option") {
      if ($2 == "band")    band[sec]    = clean($3)
      if ($2 == "country") country[sec] = clean($3)
      if ($2 == "htmode")  htmode[sec]  = clean($3)
      if ($2 == "channel") channel[sec] = clean($3)
      if ($2 == "acs_exclude_dfs") acsdfs[sec] = clean($3)
    }
  }
  END {
    s = ""
    for (k in band) if (band[k] == "5g") s = k
    if (s == "") { print "::error::出厂配置没有 band=5g 的射频"; bad = 1 }
    else {
      c = country[s]; h = htmode[s]; ch = channel[s]; ax = acsdfs[s]
      printf "  5G(%s): band=%s country=%s htmode=%s channel=%s acs_exclude_dfs=%s\n", s, band[s], c, h, ch, (ax == "" ? "(缺)" : ax)
      if (c == "" || c == "00" || c == "world") {
        print "::error::5G 国家码为空或世界域，5G 会退化成被动扫描"; bad = 1
      }
      if (ax != "1") {
        print "::error::5G 出厂配置没开 acs_exclude_dfs=1（自动选信道可能落到 DFS）"; bad = 1
      }
      if (h ~ /160/) {
        print "::error::5G 又用回 160 MHz：必含 DFS，mac80211 会拒绝扫描"; bad = 1
      }
      if (ch != "" && ch != "auto" && ch + 0 >= 52 && ch + 0 <= 144) {
        print "::error::5G 信道落在 DFS 段(52-144)，会触发 CAC 且拒绝扫描"; bad = 1
      }
    }
    exit bad ? 1 : 0
  }
' "$f" || exit 1

# 运行时兜底：把 wifi-scripts 的设备 schema 里 acs_exclude_dfs 的默认值改成 true。
# 这样即使 UCI 没写这个选项（旧配置保留、备份恢复、升级脚本没跑到），
# hostapd 生成配置时也是 acs_exclude_dfs=1，ACS 仍然避开 DFS。
root=$(cd "$(dirname "$f")/../.." && pwd)
schema="$root/usr/share/schema/wireless.wifi-device.json"
[ -f "$schema" ] || { echo "::error::找不到 schema 覆盖文件：$schema"; exit 1; }
awk '
  /"acs_exclude_dfs"/ { inblk = 1 }
  inblk && /"default"[[:space:]]*:[[:space:]]*true/ { ok = 1; inblk = 0 }
  inblk && /"default"[[:space:]]*:[[:space:]]*false/ { bad = 1; inblk = 0 }
  END {
    if (!ok || bad) { print "::error::schema 里 acs_exclude_dfs 默认值不是 true"; exit 1 }
    print "  schema 默认 acs_exclude_dfs=true"
  }
' "$schema"
