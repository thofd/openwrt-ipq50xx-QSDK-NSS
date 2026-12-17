#!/bin/sh
# easytier-core 兼容层（mini 版）
#
# 固件里 /usr/bin/easytier-core 是这个脚本。上游 luci-app-easytier 的 init
# 以三种模式调用它：
#   1) 配置文件模式： easytier-core -c /etc/easytier/config.toml
#      —— easytier-mini 原生接受 -c/--config，直接透传，零翻译。
#   2) UCI 参数模式（默认）： easytier-core --network-name X -i 10.x -d -p URL ...
#      —— mini 只接受 -c/--config-server，不认这些 flag。本脚本把它们翻译成
#         等价的 TOML 写到 /tmp/easytier-mini.toml，再 exec mini -c 该文件。
#   3) --check-config：mini 无此能力，直接返回 0（init 对校验失败也只记日志）。
#
# mini 是 POC，只实现完整版核心能力（共享 TOML 模型/peer 协议/TCP+UDP 隧道/
# TUN/DHCP/STUN/UDP 打洞/AES-GCM）。完整版独有的 flag（kcp/quic/wg、exit-node、
# port-forward、mapped-listener、tcp 打洞、protobuf 反射等）会被跳过并写日志，
# 避免 mini 因未知参数直接退出。easytier-cli 仍随镜像安装，mini 在
# 127.0.0.1:15888 暴露只读管理 RPC，LuCI 状态页照常可查 node/peer/route。

MINI=/usr/bin/easytier-mini
TOML=/tmp/easytier-mini.toml
LOG=/tmp/easytier.log
TMPD=/tmp/easytier-mini-args.$$

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') easytier-mini: $*" >>"$LOG" 2>/dev/null || true; }
cleanup() { rm -rf "$TMPD" 2>/dev/null || true; }

# 探测参数：init 用 -h 判断程序完整、用 -V 取版本号，直接转发给 mini。
case "${1:-}" in
  -h|--help|-V|--version) exec "$MINI" "$@" ;;
esac

# --check-config：mini 不提供预校验；init 失败也仅记日志，直接返回 0。
if [ "${1:-}" = "--check-config" ]; then
  log "--check-config 在 mini 下跳过（mini 不提供配置预校验）"
  exit 0
fi

# 配置文件模式：-c/--config 且值是已有文件 → 直接透传。
if { [ "${1:-}" = "-c" ] || [ "${1:-}" = "--config" ]; } && [ -f "${2:-}" ]; then
  log "config 模式，直接交给 mini: $2"
  exec "$MINI" "$@"
fi

# ---- UCI 参数模式：把 flag 翻译成 TOML ----
mkdir -p "$TMPD"
trap cleanup EXIT INT TERM
: >"$TMPD/peers"          # 每行一个 peer URI（原始值）
: >"$TMPD/proxy"          # 每行一个 proxy_network（原始值）
: >"$TMPD/stun"           # 每行一个 stun server（原始值）
: >"$TMPD/listeners"      # 每行一个 listener 字符串（已含 tcp:// 前缀）
network_name=""
network_secret=""
ipv4=""
ipv6=""
dhcp=0
no_tun=0
instance_name=""
hostname=""
dev_name=""
machine_id=""

toml_quote() {
  # 转义 TOML 基本字符串里的反斜杠与双引号
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --network-name)    network_name="${2:-}"; shift 2 ;;
    --network-secret)  network_secret="${2:-}"; shift 2 ;;
    -i)                ipv4="${2:-}"; shift 2 ;;
    --ipv6)            ipv6="${2:-}"; shift 2 ;;
    -d)                dhcp=1; shift ;;
    -p)                printf '%s\n' "${2:-}" >>"$TMPD/peers"; shift 2 ;;
    -n)                printf '%s\n' "${2:-}" >>"$TMPD/proxy"; shift 2 ;;
    -m)                instance_name="${2:-}"; shift 2 ;;
    --machine-id)      machine_id="${2:-}"; shift 2 ;;
    --hostname)        hostname="${2:-}"; shift 2 ;;
    --dev-name)        dev_name="${2:-}"; shift 2 ;;
    --no-tun)          no_tun=1; shift ;;
    -l)
      # init 传的是 tcp:11010 / udp:11010；mini 只认 tcp:// / udp://
      v=${2:-}
      case "$v" in
        tcp:*) printf 'tcp://0.0.0.0:%s\n' "${v#tcp:}" >>"$TMPD/listeners" ;;
        udp:*) printf 'udp://0.0.0.0:%s\n' "${v#udp:}" >>"$TMPD/listeners" ;;
        *) log "跳过 mini 不支持的 listener: $v" ;;
      esac
      shift 2
      ;;
    --stun-servers)    printf '%s\n' "${2:-}" >>"$TMPD/stun"; shift 2 ;;
    --console-log-level|--log-level) shift 2 ;;   # mini 无 logger 控制
    --enable-*|--disable-*|--exit-nodes|--manual-routes|--relay-network-whitelist|\
    --mapped-listeners|--port-forward|--socks5|--compression|--bind-device|\
    --encryption-algorithm|--socket-mark|--udp-whitelist|--tcp-whitelist|\
    --foreign-relay-bps-limit|--tld-dns-zone|--instance-recv-bps-limit|\
    --rpc-portal-whitelist|--default-protocol|--mtu|--multi-thread|\
    --multi-thread-count|--use-smoltcp|--latency-first|--enable-exit-node|\
    --disable-p2p|--relay-all-peer-rpc|-r|-e|-u)
      log "mini 不支持，跳过参数: $1"; shift 2 ;;
    *) log "mini 未知参数，跳过: $1"; shift ;;
  esac
done

# 生成 TOML（mini 与完整版共享同一套 TOML 配置模型）
{
  [ -z "$instance_name" ] || printf 'instance_name = "%s"\n' "$(toml_quote "$instance_name")"
  [ -z "$machine_id" ] || printf 'machine_id = "%s"\n' "$(toml_quote "$machine_id")"
  [ -z "$hostname" ] || printf 'hostname = "%s"\n' "$(toml_quote "$hostname")"
  [ -z "$dev_name" ] || printf 'dev_name = "%s"\n' "$(toml_quote "$dev_name")"
  [ -z "$ipv4" ] || printf 'ipv4 = "%s"\n' "$(toml_quote "$ipv4")"
  [ -z "$ipv6" ] || printf 'ipv6 = "%s"\n' "$(toml_quote "$ipv6")"
  [ "$dhcp" -eq 0 ] || printf 'dhcp = true\n'
  [ "$no_tun" -eq 0 ] || printf 'no_tun = true\n'

  if [ -s "$TMPD/listeners" ]; then
    printf 'listeners = [\n'
    awk '{printf "    \"%s\",\n", $0}' "$TMPD/listeners"
    printf ']\n'
  fi
  if [ -s "$TMPD/proxy" ]; then
    printf 'proxy_networks = [\n'
    awk '{gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); printf "    \"%s\",\n", $0}' "$TMPD/proxy"
    printf ']\n'
  fi
  if [ -s "$TMPD/stun" ]; then
    printf 'stun_servers = [\n'
    awk '{gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); printf "    \"%s\",\n", $0}' "$TMPD/stun"
    printf ']\n'
  fi
  if [ -n "$network_name" ] || [ -n "$network_secret" ]; then
    printf '[network_identity]\n'
    [ -z "$network_name" ] || printf 'network_name = "%s"\n' "$(toml_quote "$network_name")"
    [ -z "$network_secret" ] || printf 'network_secret = "%s"\n' "$(toml_quote "$network_secret")"
  fi
  if [ -s "$TMPD/peers" ]; then
    awk '{gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); printf "\n[[peer]]\nuri = \"%s\"\n", $0}' "$TMPD/peers"
  fi
} >"$TOML"

log "UCI 参数已翻译为 TOML，交给 mini: $TOML"
exec "$MINI" -c "$TOML"
