# 802.11s on this image

Works. Two `h3c_magic-rc3000-v2` boards form one bridged segment over the air with
no cable between them, verified 2026-12-08 on the images from run 47024048375's
successors (`25.12.6`, `r33311-981c978eff`).

The mesh runs on **2.4 GHz, on the host path**. That is not a preference; it is the
only combination that forwards frames at all.

## Why the mesh radio cannot be an NSS radio

`ath11k_nss_opmode()` in `991-ath11k-nss-wifili-offload.patch` maps AP, STA, IBSS and
MONITOR. A mesh point has no case: ath11k reuses `WMI_VDEV_TYPE_AP` for
`NL80211_IFTYPE_MESH_POINT` and distinguishes it only by `vdev_subtype`. So an
offloaded mesh vdev registers with NSS looking like an AP, and NSS then has no mesh
path for a four-address frame. It does not except those frames to Linux either -
it drops them.

The failure is quiet and easy to misread as an RF problem:

```
iw dev phy0-mesh0 station dump        # plink: ESTAB, signal -42 dBm
cat /sys/class/net/phy0-mesh0/statistics/rx_bytes   # 0
cat /sys/class/net/phy0-mesh0/statistics/tx_bytes   # 113147 and climbing
ping -c4 <peer>                       # 100% packet loss
```

Both ends peer, both ends transmit, neither receives. `qca-nss-wifi-meshmgr` does not
help: it is built and shipped, but `lsmod` shows its reference count at 0 — this
driver never calls it. The fix is not a module, it is the offload mask.

## The mask, and why slot 0

NSS owns a radio's Rx ring as a whole, so "AP on NSS, mesh on the host" is not
available. The choice is per radio, and slot 0 is the internal radio, the 2.4 GHz one
(`c000000.wifi`; see `docs/FINDINGS.md`). `files/etc/modules.d/34-ath11k-nss` therefore
ships:

```
ath11k nss_offload_mask=2 nss_refill_hold=2 frame_mode=2
```

`refill_hold` has to match: it is only read at module load, and a slot whose ring is
held but whose offload bit is clear can receive nothing. Raising this to `3` and
bouncing wifi does not work either — NSS has already taken the ring.

5 GHz keeps slot 1 and with it the NSS fast path, the ~200 Mbit/s STA relay included.

## Turning it on

`files/etc/config/wireless` ships a `mesh0` iface on `radio0`, disabled. Enable it on
every board that should join, with the same `mesh_id` and key:

```
uci set wireless.mesh0.disabled='0'
uci set wireless.mesh0.mesh_id='pzl8-mesh'
uci set wireless.mesh0.key='...'
uci commit wireless
wifi reload
```

No reboot: slot 0 is already off NSS at boot, so `wifi reload` is enough. The shipped
`mesh_id` and key are public in this repository — change both, or any other board
flashed with this image that has mesh enabled will join your segment. The shipped
`encryption` is `sae`; an open 802.11s link accepts anyone who guesses the mesh id,
and `none` was only used while bringing this up.

## Handing the path table to NSS (added, not yet built)

Everything above keeps the mesh on the host path. To let NSS forward it instead, the
driver needs mac80211's path table — NSS will not learn 802.11s paths by itself.

Two patches add that interface and nothing else:

- `401-mac80211-add-mesh-offload-hooks.patch` — `mesh_pathtbl.c` and `mesh_hwmp.c`
  call `drv_config_mesh_offload_path()` whenever a path is added, refreshed or
  deleted; a driver can call `ieee80211_mesh_path_offld_change_notify()` to push
  hardware-learned paths back. The TTL, refresh-time and forwarding knobs are
  copied into `bss_conf` as plain values, so no new `BSS_CHANGED` bit is needed.
- `402-mac80211-flush-mesh-paths-on-restart.patch` — flush the tables when a mesh
  iface is reconfigured over an offloaded one; otherwise mac80211 keeps its paths
  while the hardware has forgotten them and every update becomes a failed `UPDATE`.

Both are adapted from `kuncy7/openwrt-nss-edma`, which runs backports 7.2. This tree
runs 6.18.55. Adapted, **not** copied: that line reaches the same hooks through
`199-001-mac80211-add-nss-support`, which teaches mac80211 to talk to the QSDK
driver. `991-ath11k-nss-wifili-offload.patch` here is a different driver with its
own `nss.c`, so pulling in 199 would mean replacing it. That is why 401 carries only
the mesh half and keeps clear of `SUPPORTS_NSS_OFFLOAD`, `BSS_CHANGED_NSS_*` and
`ieee80211_nss_bss_info_change_notify`: any one of them means half of the other
stack came along.

Nothing implements `config_mesh_offload_path` yet, so the hooks are dead code on
this image: `ath11k` never sets the hw flag, `drv_config_mesh_offload_path()`
returns early, and the mesh stays on the host path. That is the next piece of work,
and it is the one that cannot be skipped — it has to map mac80211's mpath entries
onto NSS mesh objects, peers included.

## What it costs

| | measured |
|---|---|
| ping across the mesh | 4/4, 0% loss, 5.7–44.8 ms |
| iperf3, one direction | 31.4 → 30.4 Mbit/s (Retr 14) |
| iperf3, reversed | 28.4 → 27.8 Mbit/s (Retr 30) |
| relay through the mesh | peer reaches the upstream gateway in 4–20 ms, `223.5.5.5` in 11–13 ms |
| 2.4 GHz AP on the host path | 25.8 Mbit/s, CPU 90% idle, channel 65% busy |

The 2.4 GHz AP losing its NSS fast path costs nothing measurable here: the air is the
limit, not the forwarding path. The 2.4 GHz STA relay moves to the host path with it,
which is the safer of the two anyway — at mask 3 that vdev hits the same missing-peer
problem until 996 taught the AP/STA branch to add a peer, and 996 was only exercised
on 5 GHz.

About 30 Mbit/s is what 2.4 GHz HE20 gives on a crowded channel; the peer reported
103 Mbit HE-MCS4 HE-NSS2 with zero retries, so the link is not the constraint. Mesh and
AP share one radio's airtime, so a busy AP halves this again. Moving the mesh to
5 GHz would raise it, and would take 5 GHz's AP and relay off NSS with it — around
140 Mbit/s for both.

## Traps

**Never leave an Ethernet cable between two nodes with the mesh up.** Both bridges
carry the mesh port and the wire, STP is off, and the result is a loop: throughput
falls to ~2 Mbit/s with hundreds of TCP retransmissions, and `dmesg` fills with
`br-lan: received packet on eth1 with own address as source address`. After one end
drops its port, the other end's FDB entry stays on the dead wire for 300 s —
`ip neigh flush all` clears it. There is no `bridge` command on this image.

**phy numbering is not stable.** Two boots of the same board put 2.4 GHz on `phy0`
and `phy1` in either order, so the mesh vdev is `phy0-mesh0` on one boot and
`phy1-mesh0` the next. `c000000.wifi` / `b00a040.wifi` in `/etc/config/wireless` do
not move. Never key a script off the phy or netdev name; read `iw dev <x> info` or
find it with `ls /sys/class/net | grep mesh`.

**`iw dev <mesh> get mesh_param` with no argument prints help, not values.** Ask for
one: `iw dev phy0-mesh0 get mesh_param mesh_fwding`.
