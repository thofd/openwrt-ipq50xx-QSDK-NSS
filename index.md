# 固件与软件包

这棵树每次构建产出两样东西：固件镜像，以及**这次构建自己的软件包仓库**。
kmod 依赖 `kernel=<版本>~<vermagic>`，只能装在同一个构建的镜像上，
所以每个构建的包放在自己的目录里，不覆盖别的构建。

本次构建 **`build-20261211_181746`**

| | |
|---|---|
| OpenWrt | `v25.12.6` (`64900e756e`) |
| 本仓库 | `121d355` |
| 构建时间 | 2026-12-11 11:06 UTC |
| 软件包 | 124 个 |
| 镜像 | 3 个文件，1 个机型 |

## 软件包源

镜像里已经把这次构建的源写在第一行，`apk update` 之后就能装本构建的 kmod：

```sh
apk update
apk add kmod-fs-ext4        # 举例，任何本构建编出来的包都可以
```

其它构建的镜像要换成自己那个目录：

```
https://thofd.github.io/openwrt-ipq50xx-QSDK-NSS/build-20261211_181746/packages.adb
```

索引：[`packages.adb`](build-20261211_181746/packages.adb)（APK v3，本构建 124 个包）。

**只 `apk add`，不要 `apk upgrade`**。源里有 `kernel-*`，整体升级等于换内核，
而这棵树的内核是打过补丁的，换上去的包没人测过。

## 固件

### 升级（已经跑 OpenWrt）

| 机型 | 文件 | 大小 | sha256 | 下载 |
|---|---|---|---|---|
| H3C Magic RC3000 HW-B | `openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-sysupgrade.bin` | 22.9 MB | `de8a6d61f52ce419…` | [下载](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/download/build-20261211_181746/openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-sysupgrade.bin) |

### 从厂商固件写入

| 机型 | 文件 | 大小 | sha256 | 下载 |
|---|---|---|---|---|
| H3C Magic RC3000 HW-B | `openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-factory.ubi` | 24.0 MB | `f7a6289563331ef1…` | [下载](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/download/build-20261211_181746/openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-squashfs-factory.ubi) |

### 内存启动

| 机型 | 文件 | 大小 | sha256 | 下载 |
|---|---|---|---|---|
| H3C Magic RC3000 HW-B | `openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-initramfs-uImage.itb` | 22.5 MB | — | [下载](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/download/build-20261211_181746/openwrt-qualcommax-ipq50xx-h3c_magic-rc3000v1-HW-B-initramfs-uImage.itb) |

完整的校验和：[`sha256sums`](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/download/build-20261211_181746/sha256sums)。

## 其它构建

只保留最近 4 个构建；更早的目录已删除，用那些构建的镜像装包需要重新刷机。

- `build-20261211_181746` — [包索引](build-20261211_181746/packages.adb) · [Release](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/tag/build-20261211_181746)
- `build-20261211_152304` — [包索引](build-20261211_152304/packages.adb) · [Release](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/tag/build-20261211_152304)
- `build-20261210_112216` — [包索引](build-20261210_112216/packages.adb) · [Release](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/tag/build-20261210_112216)
- `build-20261210_101203` — [包索引](build-20261210_101203/packages.adb) · [Release](https://github.com/thofd/openwrt-ipq50xx-QSDK-NSS/releases/tag/build-20261210_101203)

## 文档

- [完整说明](manual.html) · [English](README.en.html)
- [刷机与恢复](docs/RECOVERY.html) · [H3C 机型](docs/H3C.html) · [WIFILI 数据面](docs/WIFILI.html)
