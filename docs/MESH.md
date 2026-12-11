# 802.11s on this image

Works on the host path. Two `h3c_magic-rc3000-v2` boards form one bridged segment over
the air with no cable between them, verified 2026-12-08 on the images from run
47024048375's successors (`25.12.6`, `r33311-981c978eff`), which predate the mesh
offload.

The mesh runs on **2.4 GHz, on a fixed channel**. Both are measured, and the channel is
not a preference: `radio0` ships as `channel='auto'`, and a mesh iface on an ACS radio
never joins. See "Turning it on" below.

How the frames travel is what changed with 998. Up to then the only combination that
forwarded was the host path, and the mask can still select it. On this image the vdev
goes to the NSS mesh manager instead, and the two-node test that 998 needed is what
showed it not forwarding: the vdev registered, peered and delivered nothing. 999 is the
fix — the vdev was not configured as a mesh link and the frames were going to the wrong
place — see the last section for what was measured and what changed.

## The failure that `mask=2` worked around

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
help on its own without 998: it is built and shipped, but `lsmod` showed its reference
count at 0 through this whole failure — nothing called it. (On this image it now reads
`1 ath11k`.) A mesh path is not enough either, which is what the two-node test found:
998 gave the driver one and this symptom survived. 999 closed the rest of the gap — see
the last section — and `mask=2` remains the fallback that does not depend on any of it.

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

That is only viable because of 998 and 999: without a mesh path, an offloaded mesh vif
peers and then drops every four-address frame, and with a path but a vdev that is not
configured as a mesh link it does the same. If 802.11s turns out broken on this image,
the one-line fallback is the configuration that shipped before 998 existed:

```
ath11k nss_offload_mask=2 nss_refill_hold=2 frame_mode=2
```

At mask 2 the mesh vdev never enters NSS at all — `ath11k_nss_vif_event()` returns
before `ath11k_nss_vdev_create()` — so radio 0 forward 802.11s on the host path, which
is measured to cost nothing for an AP there (CPU 90% idle, 25.8 Mbit/s on a channel
65% busy: the air is the limit, not the path).

5 GHz keeps slot 1 and with it the NSS fast path, the ~200 Mbit/s STA relay included.

## Turning it on

`files/etc/config/wireless` ships a `mesh0` iface on `radio0`, disabled. Pin the radio
first, then enable the iface on every board that should join, with the same `mesh_id`
and key:

```
uci set wireless.radio0.channel='6'     # a mesh cannot join an ACS radio
uci set wireless.mesh0.disabled='0'
uci set wireless.mesh0.mesh_id='pzl8-mesh'
uci set wireless.mesh0.key='...'
uci commit wireless
wifi reload
```

**The channel line is not optional, and leaving it out fails quietly.** With
`channel='auto'` the join fails, the iface sits `UP` without carrier, and no NSS handle
is ever created — so nothing downstream complains either. Measured on this board across
two boots, `channel='auto'` and `mesh0` enabled:

```
daemon.err wpa_supplicant: phy0-mesh0: Could not join mesh
iw dev phy0-mesh0    # type mesh point, no channel line, NO-CARRIER
dmesg | grep 'mesh handle'   # nothing
```

With `channel='6'` the same boot gives `MESH-GROUP-STARTED` and `nss: mesh handle 15 up`
seconds apart, in the one boot. There is no way to keep ACS and have a mesh on the same
radio: a mesh point takes the radio's channel, it cannot pick its own.

No reboot is needed once the radio has a fixed channel — `wifi reload` recreates the
iface and the mesh joins. Rebooting is still the honest test, because the boot path
reaches `vdev_up` through a different sequence than a reload does.

The shipped `mesh_id` and key are public in this repository — change both, or any other
board flashed with this image that has mesh enabled will join your segment. The shipped
`encryption` is `sae`; an open 802.11s link accepts anyone who guesses the mesh id, and
`none` was only used while bringing this up.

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

Every row above was measured on the **host-path** build, which is what `mask=2` still
selects. The offloaded path has no throughput numbers yet, because it has not carried a
frame between two nodes.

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

## Handing the path table to NSS (998 + 999)

The rest of this document describes the host-path mesh, which costs a radio its NSS
fast path. 998 is the other half: the driver hands a mesh vdev to the NSS mesh manager,
so 802.11s forwards in the firmware and the radio keeps its offload. It is what the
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

**What the board says, at boot** (`build-20261209_090045`, `mask=3`, `channel=6`,
rebooted, no manual `wifi up`):

```
   34.991  nss_wifi_meshmgr_if_create_sync: Successfully registered encap and decap iface for Mesh
   34.992  nss_wifi_meshmgr_if_create_sync: WiFi Mesh interface count:1.
   34.992  ath11k c000000.wifi: nss: mesh handle 15 up on phy0-mesh0, link 31
10:30:05  wpa_supplicant: phy0-mesh0: MESH-GROUP-STARTED ssid="pzl8-mesh"
```

No `nss: mesh …` warning of any kind, and `lsmod` reads
`qca_nss_wifi_meshmgr 28672 1 ath11k` — the manager is referenced by the driver, which
it was not before 998. `phy0-mesh0` is `UP`/`LOWER_UP` on channel 6.

What that does **not** prove is that a four-address frame traverses the firmware, and
on the first two boards it was put on, it did not. With the wire between them pulled:

```
B1  phy0-mesh0: tx_packets 4299 → 4843, rx_packets 0
B2  phy0-mesh0: tx_packets 2675, rx_packets 0
B2  nss_rxstats: data=18665 ext=4093  → unchanged across 15 s and 14 frames
    peer link ESTAB at -17 dBm, HWMP plink frames cross, ping 100 % lost
    encryption=none: identical
```

Registration was green and nothing was forwarded, so the fault was below the manager's
table: the vdev was not the kind of vdev the frames needed. 999 changes three things
about that, and one about the handle's lifetime.

- **The vdev was an AP and nothing more — and that was never the bug.** ath11k has no
  mesh vdev type: `ath11k_mac_op_add_interface()` maps `NL80211_IFTYPE_MESH_POINT` onto
  `WMI_VDEV_TYPE_AP` + `WMI_VDEV_SUBTYPE_MESH_11S`, so `ath11k_nss_opmode()` returned
  `AP` for it, which is right: a link vdev does beacon, and its plink peers do become
  stations. (A first cut of 999 added a `WMI_VDEV_TYPE_MESH_POINT` case here. That
  constant does not exist — the build stopped on it — and the case was dead anyway.
  What stands in its place is a note saying why it must not come back.)
- **`mesh_mode_en` and `vap_ext_mode` were left at 0** in that same configuration
  message, so the vdev read its traffic as an AP's FromDS frames and looked for a peer
  per destination — a mesh frame's destination being by definition not one of its peers.
  Those two fields are what make it a mesh link, and the manager's role named.
- **`ath11k_nss_tx()` handed every frame to the link vdev.** That vdev forwards to the
  stations it has peers for, and a mesh frame's destination is by definition not one of
  them — only the manager knows where it goes. Mesh frames now go to
  `nss_wifi_meshmgr_tx_buf()` and its encapsulation interface.
- **The conversion had to become mesh-aware** as a consequence. A frame from mac80211
  has already had its path resolved, so addr1..4 are hop addresses; the MSDU's own
  destination and source are addr3/addr4 or the address extension, and the Mesh Control
  header has to come off with the 802.11 one. `ieee80211_get_DA/SA()` returned the next
  hop and this node's own mesh address.

The fourth change is not about forwarding. Taking the mesh vdev down left the manager's
handle, and the netdev references it takes at creation, alive — so mac80211 could never
unregister the netdev again:

```
unregister_netdevice: waiting for phy0-mesh0 to become free. Usage count = 2
```

The radio then never comes back, and every later `wifi reload` hangs on that line. At
`mask=2` the count is 0 and radio 0 bounces cleanly, which is why the fault only showed
up once the mask went to 3. The handle now goes down with the interface.

The criterion for whether all of that worked is unchanged, and still needs a second
node: `rx_bytes` across the mesh must climb. Link `ESTAB` with `rx_bytes` pinned at 0
is what the four points above are measured against.

**One switch, not three**, and the way back has to be obvious. If 802.11s must work and
the offload turns out to be wrong, it is `mask=2 refill_hold=2` in
`files/etc/modules.d/34-ath11k-nss` and a reboot: that takes radio 0
out of NSS entirely, mesh vdev included, and puts it back on the host path this
document opened with. It is the configuration that shipped before 998, and the one that
forwarded 8/8 and 20/20 at 1400 bytes on the two boards 998 was tested against.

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
