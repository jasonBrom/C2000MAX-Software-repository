# 网易 UU 游戏加速器 · C2000MAX 原厂版

目标为 C2000MAX 原厂 `3.0.1.n0.c0`、内核 `6.12.94~af9a5436619ffd542068ed848a54b127-r1`。原插件为 Openwrt.org 的 LuCI 应用，Jason_Brom 维护 39 固件适配，游戏加速核心由网易提供。本目录从 39 的 `1.0-r18` 移植，沿用包名 `luci-app-uugamebooster`。[39 源码](https://github.com/jasonBrom/immortalwrt-c2000-max/tree/4adc8966f766ece17b739d468b42ac301ec7fa0f/package/custom/luci-app-uugamebooster) · [版权说明](NOTICE)

## 安装和使用

在「软件包管理 → 软件商店」检查更新，安装「网易 UU 游戏加速器」。点「打开」，或从「更多 → 网络」进入。安装后默认停用。打开「启用加速服务」，选择核心并点「应用设置」，等待页面显示核心已启动，再在同一局域网的 UU 主机加速 App 中绑定设备。首次启用以及设备重启后需要能访问网易下载服务。页面分别显示核心启动、App 激活、收到加速配置、安装转发规则和隧道启用。页面会核对 UU 记录的转发规则是否仍在原厂防火墙中。隧道状态来自运行中的核心或本次配置指定的 TUN 接口，游戏延迟请以实际对局为准。点击二维码或 Android 设置图可在当前页预览并切换到原始大小。

## 原厂适配

- 原厂使用 fw3 和 iptables-legacy。启动器为 UU 提供独立的工具目录，使用原厂 IPv4、IPv6 过滤工具，并记录 UU 经该入口创建的规则。原厂系统与 OpenClash 各自使用原有工具。
- 包中提供 UU 专用的 iproute2 可执行文件、iptables 的 socket 扩展，以及针对原厂内核编译的三个 socket 匹配模块。安装依赖锁定内核包版本，加载模块前校验运行内核的 BTF。包管理器可以保留原厂的 `ip-tiny`。
- 启用时通过原厂 `mtkhnat` 暂停流量加速。已有的原厂暂停标记会被保留。插件通过自己创建的标记识别恢复责任。
- 默认使用 OpenWrt ARM64，可选支持 PC 和手机游戏加速的 H3C NX30 Pro 兼容核心。旧版升级沿用通用核心。切换时先停止旧进程并清理其运行目录，再从所选核心的网易发布接口下载核心，按官方摘要、归档布局和 ELF 架构校验。核心位于 `/tmp/uu`。安装包中的文件来源见[版权说明](NOTICE)。
- H3C 兼容模式使用本机的型号和 LAN MAC，通过原厂流量加速控制程序处理核心的清理请求。
- 停用会结束核心和守护进程，清理 UU 的临时文件、规则和隧道，释放 UU 持有的加速锁。卸载另会移除本机启用设置、页面和开机入口。其他服务正在使用的模块由内核引用计数保护。

## 构建

准备 39 的 OpenWrt 编译树（已编译 iptables 1.8.10 和目标工具链）、原厂 Image、原厂 BTF 和随原厂固件提供的模块目录。构建机需要 Bash、fakeroot、rsync 和 Python pyelftools。两个工作目录均使用本机 Linux 文件系统。

```sh
cd src/official-uugamebooster
bash kmods/prepare.sh "$SDK39" "$STOCK_IMAGE" "$STOCK_BTF" "$STOCK_MODULES" "$NEW_LINUX_DIR"
bash build.sh "$SDK39" "$NEW_LINUX_DIR" "$OUT" "$SIGN_KEY"
```

页面使用本地 daisyUI 样式和网易主机加速 App 图标。修改页面样式后，在本目录执行以下命令重新生成随包分发的 CSS。

```sh
npm ci --prefix ../official-apk-manager/ui
node build-ui.cjs
```

正式构建使用仓库管理器签名身份，脚本用仓库公钥验签。socket 模块源码来自 39 Linux 6.12.94 树中的 `net/{ipv4,ipv6}/netfilter/nf_socket_ipv*.c` 和 `net/netfilter/xt_socket.c`。用户态 socket 扩展来自同树的 iptables 1.8.10。私有 iproute2 可执行文件取自仓库固定的 OpenWrt 官方 `ip-full 6.18.0-r2`，构建时核对签名索引和原包 SHA-256。[iproute2](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/) · [iptables](https://git.netfilter.org/iptables/)

## 验证范围

在 ARM64 QEMU 中使用原厂内核和根文件系统，验证了管理器 1.9.8-r1 的安装预览、确认安装、应用索引与卸载。从 1.0.0-r19 升级后，通过已登录的 LuCI 页面验证了启用、双向切换、停用及 H3C 运行中卸载。procd 启动了 OpenWrt ARM64 v14.12.2 和 H3C NX30 Pro v14.14.4，状态接口返回实际运行版本。IPv4 和 IPv6 回环 UDP 流量均命中 socket 匹配规则。运行时卸载后，UU 规则和加速标记已清理，原有测试链仍在，防火墙和 HNAT 配置文件的 SHA-256 与测试前相同。

核心启动测试使用从网易下载并校验的发布归档，在隔离网络中重放下载。页面在 360、390 和 1100 像素宽度下验证了核心选择、绑定图示、亮暗配色和换行。硬件转发、手机账号绑定及实际游戏时延仍需 C2000MAX 实机验证。
