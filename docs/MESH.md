# 802.11s on this image

Works. Two `h3c_magic-rc3000-v2` boards form one bridged segment over the air with
no cable between them, verified 2026-12-08 on the images from run 47024048375's
successors (`25.12.6`, `r33311-981c978eff`).

The mesh runs on **2.4 GHz**. That much is measured. How it forwards is the part
that changed: up to 998 the only working combination was the host path, and that is
still the fallback the mask can select; on this image the vdev goes to the NSS mesh
manager instead, which is the code 998 adds and the only part of this document that
has not been on the air yet.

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
help on its own: it is built and shipped, but `lsmod` shows its reference count at 0 —
nothing calls it. The fix is either to keep that radio off the NSS, or to give the
driver a mesh path (998 below, which is what the shipped mask now relies on).

## The mask

NSS owns a radio's Rx ring as a whole, so "AP on NSS, mesh on the host" is not
available. The choice is per radio, and slot 0 is the internal radio, the 2.4 GHz one
(`c000000.wifi`; see `docs/FINDINGS.md`).

`files/etc/modules.d/34-ath11k-nss` ships both radios offloaded:

```
ath11k nss_offload_mask=3 nss_refill_hold=3 frame_mode=2
```

`refill_hold` has to match: it is only read at module load, and a slot whose ring is
held but whose offload bit is clear can receive nothing. Changing this needs a reboot
— NSS has already taken the ring by the time userspace runs.

That is only viable because of 998: without a mesh path, an offloaded mesh vif peers
and then drops every four-address frame. If mesh turns out broken on this image, the
one-line fallback is the configuration that shipped before 998 existed:

```
ath11k nss_offload_mask=2 nss_refill_hold=2 frame_mode=2
```

At mask 2 the mesh vdev never enters NSS at all — `ath11k_nss_vif_event()` returns
before `ath11k_nss_vdev_create()` — so radio 0 forward 802.11s on the host path, which
is measured to cost nothing for an AP there (CPU 90% idle, 25.8 Mbit/s on a channel
65% busy: the air is the limit, not the path).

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

## Handing the path table to NSS (401/402: built; 998: see below)

Without a path table in the firmware, the mesh has to stay on the host path. To let
NSS forward it instead, the driver needs mac80211's path table — NSS will not learn
802.11s paths by itself.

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

`config_mesh_offload_path` is implemented by 998 (below), which is what lets the
shipped mask put the mesh radio on NSS. Until 998 landed, the hooks were dead code:
`ath11k` never set the hw flag, `drv_config_mesh_offload_path()` returned early, and
the mesh stayed on the host path. Mapping mac80211's mpath entries onto NSS mesh
objects was the piece that could not be skipped.

## What it costs

| | measured |
|---|---|
| ping across the mesh | 4/4, 0% loss, 5.7–44.8 ms |
| iperf3, one direction | 31.4 → 30.4 Mbit/s (Retr 14) |
| iperf3, reversed | 28.4 → 27.8 Mbit/s (Retr 30) |
| relay through the mesh | peer reaches the upstream gateway in 4–20 ms, `223.5.5.5` in 11–13 ms |
| 2.4 GHz AP on the host path | 25.8 Mbit/s, CPU 90% idle, channel 65% busy |

The 2.4 GHz AP losing its NSS fast path costs nothing measurable here: the air is the
limit, not the forwarding path. The 2.4 GHz STA relay moved with it, which was the
safer of the two anyway — at mask 3 that vdev hits the missing-peer problem until 996
taught the AP/STA branch to add a peer, and 996 was only exercised on 5 GHz. Those
numbers are why the mask shipped as 2 at the time; 998 is what makes 3 defensible.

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

## Handing the path table to NSS (998: built, not yet on the air)

Everything above describes the host-path mesh, which costs a radio its NSS fast path.
998 is the other half: the driver hands a mesh vdev to the NSS mesh manager, so
802.11s forwards in the firmware and the radio keeps its offload. It is what the
shipped `mask=3` depends on.

**Why a mesh vdev needs more than a vdev.** NSS offloads an AP by registering a VAP
and its peers; a four-address mesh frame is not addressed to a peer and cannot be
resolved that way. The firmware keeps a separate path table — destination, next hop,
metric, expiry — and `qca-nss-wifi-meshmgr.ko` is the client that programs it. Three
pieces, in the order the manager wants them:

| piece | where | what |
|---|---|---|
| vdev creation | `ath11k_nss_vdev_up()` | `nss_wifi_meshmgr_if_create_sync()` with TTL/refresh/proxy mode, then `..._assoc_link_vap_sync()` for the link vdev, then `..._if_up()` |
| peer mapping | unchanged | the link vdev's peers are the AP's; what was missing was the association above |
| path sync, host→NSS | `config_mesh_offload_path` op | mpath/proxy add, update, delete |
| path sync, NSS→host | the manager's event callback | refresh, expiry, delete, path-not-found, proxy learn/add/update → `ieee80211_mesh_path_offld_change_notify()` |

**It is created at `vdev_up`, not at `vdev_create`, and that is the whole difference
from the vendor patch.** `nss_wifi_meshmgr_if_create_sync()` calls `dev_hold()` on the
netdev; at `add_interface` the netdev is not registered yet and `dev_hold()` faults —
the same fault that makes `ath11k_nss_vdev_create()` store the pointer and never touch
it. `bss_info_changed` runs after the interface is up, so the hold is safe there.

**One switch, not three.** Nothing here has been on the air yet, so the way back has to
be obvious. If 802.11s must work and 998 turns out to be wrong, it is `mask=2
refill_hold=2` in `files/etc/modules.d/34-ath11k-nss` and a reboot: that takes radio 0
out of NSS entirely, mesh vdev included, and puts it back on the host path this
document opened with. It is the configuration that shipped before 998.

- `ath11k nss_mesh_offload=0` looks like a switch and is not one. It clears the hw
  flag, so mac80211 never calls `config_mesh_offload_path()` and keeps the table to
  itself — but `ath11k_nss_mesh_up()` still hands the vdev to the manager at
  `vdev_up`, and on a radio NSS owns there is no host path left for the frames the
  manager has no path for. The mesh then associates and forwards nothing: the failure
  this whole document is about, reached by a different route.
- A refused handle is the same situation from the other side. There is no host-path
  fallback to offer because the Rx ring is NSS's, so the driver says so in `dmesg`
  rather than leaving a mesh that associates and drops everything.

403 fills `bss_conf`'s three mesh knobs at `start_mesh`. Without it a mesh that was
never reconfigured hands the driver three zeroes, and `nss_offld_mesh_forward_enabled
= 0` reads as "block forwarding" — a mesh that drops what it was asked to forward.

Still open: the path-table dump and the proxy-path expiry timer are not ported, so
`/sys/kernel/debug/ieee80211/*/ath11k/` has no mpath/mpp view and NSS-side proxy
entries age on the firmware's schedule only.
