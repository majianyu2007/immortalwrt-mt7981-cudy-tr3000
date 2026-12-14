[定制教程](https://xiabee.eu.org/customize.html) | [刷写教程](https://xiabee.eu.org/install.html)

<div align=center>
<img src="tr3000.png" height=200px align="center">
</div>

---

## TR3000 v1 128M / 122M 分卷：25.12 候选版

`TR3000 122M · 25.12 mt76 (candidate only)` 只接受手动触发，不发布 Release，不连接设备。源码和 feeds 提交固定在 `firmware/versions.lock`，第三方源码和二进制另外校验 SHA-256。软件使用 APK、mt76/mt7915e、wpad-openssl，保留精简 Tailscale，不预装 OpenClash 核心。全新初始化的无线默认关闭。

新工作流未进入默认分支时，从已有的 `ImmortalWrt Builder` 选择本开发分支，勾选 `mt76`。这一路径跳过旧版编译、发布和历史清理。

本地构建需 Linux、区分大小写的文件系统及工作流所列依赖。使用两个不存在的工作目录：
```sh
python3 -B firmware/test_verify.py
bash firmware/test-uci.sh "$PWD/uci-work"
bash firmware/build.sh "$PWD/build-2512"
```

只有实际镜像通过配置、软件包清单、设备树、FIT、SquashFS 与容量检查后才生成 `candidate/`。它不是实机验收通过的发行版。仅保留 `kernel`、`rootfs`、`rootfs_data` 分卷布局；不适用原厂版、112M、256M 或上游单 FIT 版本。没有自动回滚或引导程序更新。

**首次迁移不是直接上传 BIN。** 当前 24.10 的 FIT 升级脚本依赖不存在的 `chosen/rootdisk`。候选目录内有一个绑定同批次 BIN 摘要的 `cudy-first-hop` IPK，供旧版 LuCI 一次性使用，不安装进新固件。它增加升级检查和配置备份清单，不替换原包文件。安装后如取消升级，先在旧版软件包管理器卸载该 IPK 即可撤销。后续同布局版本使用新版原生升级入口。

首次升级前须另行核对旧系统指纹、备份实际大小和完整性、加密离机备份、旧镜像及有线恢复入口。只支持标准“保留配置”，不能强刷、整层覆盖、恢复其他设备的配置或将私人备份上传到 Actions。定制脚本及账号由本机保留清单迁移，不在镜像内；重置后不会重新生成它们。重启后检查系统日志及 `cudy-upgrade-health`，仍需现场验证四个无线网络、校园三路、DNS、F50 隔离和远程访问。失败时通过已验证的有线恢复入口装回原布局固件，恢复匹配的私人备份。

---

## 旧版 24.10 工作流（不用于上面的候选版）

### immortalwrt 源码

编译自 https://github.com/padavanonly/immortalwrt-mt798x-6.6 ，兼容 Cudy Tr3000 128M 新 flash

---

## 大分区 ubootmod 固件

本仓库默认编译的 ubootmod 固件为 112M 分区，若你想编译 122M 分区固件，请将 `diy-part2.sh` 中取消以下注释：

```sh
# set ubi to 122M
# sed -i 's/reg = <0x5c0000 0x7000000>;/reg = <0x5c0000 0x7a40000>;/' target/linux/mediatek/dts/mt7981b-cudy-tr3000-v1-ubootmod.dts
```

---

## DHCP uboot

编译自 https://github.com/weekdaycare/bl-mt798x-dhcpd 感谢大佬开源，兼容新 flash

![](/uboot.png)

128M uboot 为三分区 uboot 支持原厂 ubi 大小 64MB，扩容 ubi 分区 112MB，最大 ubi 分区 122MB

256M uboot 为单分区 uboot

---

## USB 供电控制

上游的最新源码已经打开了默认供电，具体可以见这条 [commit](https://github.com/padavanonly/immortalwrt-mt798x-6.6/commit/86356f8a2f796e5808fda25ce3e3bf6b3cc3278e)

若你想关闭 USB 供电执行命令

```bash
echo 0 > /sys/class/gpio/modem_power/value
```

恢复供电执行命令

```bash
echo 1 > /sys/class/gpio/modem_power/value
```

---

## 第三方软件包

- [OpenClash](https://github.com/vernesong/OpenClash)
- [Bandix](https://github.com/timsaya/luci-app-bandix)
- [luci-theme-aurora](https://github.com/eamonxg/luci-theme-aurora)
- [luci-app-aurora-config](https://github.com/eamonxg/luci-app-aurora-config)
- luci-app-ttyd
- luci-app-upnp
- kmod-usb-net-cdc-ether
- kmod-usb-net-rndis
- kmod-mtd-rw

---

## SSH 连接 Action

可以通过 ssh 连接到 Action 工作流来配置 `menuconfig` 。

---

## 编译注意事项

GitHub Actions 存储有限，大型软件包（如 sing-box 或 alist）建议使用预编译方式，而不是源码编译，即在编译过程中加入已经编译好现成软件包。否则你应该会碰到超长编译时间 + 超出 Action 储存。示例：

```sh
# 创建存储二进制文件的目录
BIN_DIR="$GITHUB_WORKSPACE/openwrt/files/usr/bin"
mkdir -p "$BIN_DIR"

# -------- 下载并解压 xray-core ARM64 -------
echo "Downloading xray-core..."
curl -L -o xray.zip https://github.com/XTLS/Xray-core/releases/download/v25.10.15/Xray-linux-arm64-v8a.zip
unzip -o xray.zip -d "$BIN_DIR"
chmod +x "$BIN_DIR/xray"
rm xray.zip

# -------- 下载并解压 sing-box ARM64 -------
echo "Downloading sing-box..."
curl -L -o sing-box.tar.gz https://github.com/SagerNet/sing-box/releases/download/v1.12.12/sing-box-1.12.12-linux-arm64.tar.gz
TMP_DIR=$(mktemp -d)
tar -xzf sing-box.tar.gz -C "$TMP_DIR"
mv "$TMP_DIR"/sing-box-1.12.12-linux-arm64/sing-box "$BIN_DIR"/sing-box
chmod +x "$BIN_DIR/sing-box"
rm -rf "$TMP_DIR"
rm sing-box.tar.gz
```

---

## Credits

- [bl-mt798x-dhcpd](https://github.com/weekdaycare/bl-mt798x-dhcpd)
- [bl-mt798x](https://github.com/hanwckf/bl-mt798x)
- [immortalwrtwrt](https://github.com/padavanonly/immortalwrt-mt798x-6.6)
- [P3TERX](https://github.com/P3TERX)
- [Microsoft Azure](https://azure.microsoft.com)
- [GitHub Actions](https://github.com/features/actions)
- [OpenWrt](https://github.com/openwrt/openwrt)
- [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- [Mikubill/transfer](https://github.com/Mikubill/transfer)
- [softprops/action-gh-release](https://github.com/softprops/action-gh-release)
- [Mattraks/delete-workflow-runs](https://github.com/Mattraks/delete-workflow-runs)
- [dev-drprasad/delete-older-releases](https://github.com/dev-drprasad/delete-older-releases)
- [peter-evans/repository-dispatch](https://github.com/peter-evans/repository-dispatch)

---

## License

[MIT](https://github.com/P3TERX/Actions-OpenWrt/blob/main/LICENSE) © [**P3TERX**](https://p3terx.com)
