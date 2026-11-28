# 构建与发布

## 构建输入

管理器使用随 APK 分发的 daisyUI 样式。修改页面、控件或主题后，在 `src/official-apk-manager/ui` 下运行 `npm ci` 和 `npm run build`，将生成的 `../files/daisyui.css` 与源码一起提交。路由器离线时也能加载界面。

双 PDU 分流使用 MT7987 OpenWrt SDK、对应目标库、APK v3 工具及 SDK 中的 `package/custom/dual-pdp-smart/data` 地址库。构建示例：

```sh
fakeroot python3 src/official-dual-pdu/build.py "$SDK" "$OUT/luci-app-nradio-dual-pdu-1.7.1-r1.apk" --sign-key "$DUAL_SIGN_KEY"
fakeroot python3 tools/build-manager.py "$SDK" "$OUT" --sign-key "$MANAGER_SIGN_KEY"
fakeroot python3 src/official-apk-manager/build.py "$SDK" "$OUT" --adblock --sign-key "$MANAGER_SIGN_KEY"
```

管理器使用已发布的双 PDU APK 和本仓库固定的依赖。打包机需能取得 OpenClash 的原作者发布包，或使用 `--openclash /path/to/luci-app-openclash-0.48.002.apk`。构建器核对其 SHA-256 及签名索引记录，运行时继续由原作者地址分发。[OpenClash 上游](https://github.com/vernesong/OpenClash/releases/tag/v0.48.002)。

内置的 `ip-full 6.18.0-r2` 来自 [OpenWrt 25.12 base 软件源](https://downloads.openwrt.org/releases/25.12-SNAPSHOT/packages/aarch64_cortex-a53/base/)，原始文件和当时的官方签名索引保存在 `build-inputs/nradio-3.0.1-store-deps/`。构建器通过上游索引校验原始 APK，再为原始内容附加商店安装时所需的签名。上游源码和打包规则见 [iproute2](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/) 和 [OpenWrt iproute2](https://github.com/openwrt/openwrt/tree/openwrt-25.12/package/network/utils/iproute2)。内核兼容包适配此仓库标注的原厂版本。

签名私钥由发布者在仓库外保管。正式管理器的本地索引与内核兼容包需要使用同一发布身份。更换签名身份时，需重新签署对应索引并更新验签公钥。

### 1.4.0-r1 安装验证

在无外部网络、无在线 APK 索引的 ARM64 QEMU 环境中，使用原厂 3.0.1.n0.c0 根文件系统验证了两条路径。首次安装从预装的 `ip-tiny 6.18.0-r2` 切换到 `ip-full 6.18.0-r2`，分流插件版本为 `1.6.4-r4`。升级从依赖 `ip-tiny` 的 `1.6.0-r2` 开始，原有策略文件的 SHA-256 在升级前后一致。两条路径随后都通过商店卸载了分流插件，`/sbin/ip` 继续调用 `ip-full`，网络与防火墙配置校验通过。

## 发布一个版本

1. 更新对应源码版本，在新的空目录构建，确认 APK 内记录的包名、版本和架构。在对应原厂环境测试首次安装、升级和卸载。对切换 `ip-tiny` 的改动，另外验证无网络、无 APK 缓存时的安装结果。
2. 在 `packages/<固件>/<架构>/<插件ID>/<完整版本>/` 新增 APK 与 `release.json`，按同插件已有清单格式填写变更说明、签名公钥文件名和文件 SHA-256。每次重新签名或重新打包需使用新的打包修订号。
3. 更新商店时，按[应用维护说明](store.md)修改 `catalog/apps.json` 并签署新清单。`src/official-apk-manager/files/store.json` 用于管理器初装时的内置列表。
4. 运行以下命令，提交源码、版本目录及生成的文件。CI 会检查 SHA-256、稳定目录和历史发布目录的不可变性。

```sh
python3 tools/catalog.py --write
python3 tools/catalog.py --apk "$SDK/staging_dir/host/bin/apk"
```

5. 管理器和商店插件还需按照[商店上架流程](store.md)更新版本、递增清单修订并签署清单，设备才能检测到新版。
6. 为每个新版本创建同名 Git 标签和 GitHub Release。上传版本目录内的同一个 APK、对应公钥及该版 SHA256SUMS。发布后核对下载文件的 SHA-256。需要回滚时从历史 Release 取包，并先核对该版本的依赖和配置兼容性。[全部发布](https://github.com/jasonBrom/C2000MAX-Software-repository/releases)。
