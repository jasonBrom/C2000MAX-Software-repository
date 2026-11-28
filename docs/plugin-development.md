# 为 C2000MAX 开发第一个 LuCI 插件

下面做一个只读的「固件信息」页面。在 C2000MAX 原厂 3.0.1 上，它出现在「更多 → 系统」。示例用本仓库相同的 APK v3 工具构建。准备一套 Linux 或 WSL 环境，安装 `fakeroot` 和 `openssl`，把 `SDK` 指向带有 `staging_dir/host/bin/apk` 的 OpenWrt SDK。在同一个 shell 中按顺序运行示例。

## 1. 写页面，注册路由

从仓库根目录开始。LuCI 控制器决定页面入口，模板负责显示内容。包名、本地目录和 LuCI 路由各有用途，发布后应保持稳定。

```sh
app=src/status-example
mkdir -p "$app/files"
cat > "$app/files/controller.lua" <<'LUA'
module("luci.controller.nradio_adv.nrstatusdemo", package.seeall)
function index()
    local page = entry({"nradioadv", "system", "nrstatusdemo"},
        template("nrstatusdemo"), "固件信息", 90, true)
    page.show = true
    page.icon = "nradio-storage"
end
LUA
cat > "$app/files/view.htm" <<'HTML'
<%+header%>
<h2>固件信息</h2>
<pre><%=pcdata(require("nixio.fs").readfile("/etc/openwrt_release") or "")%></pre>
<%+footer%>
HTML
```

这里沿用原厂 LuCI 的登录权限。需要写配置的插件可以参考双 PDU 的 `post("action")` 入口和带 token 的页面请求，写接口在后端校验参数。自定义图标应分别检查原厂「更多」的入口、原厂应用卡片和管理器商店卡片，三处取图方式不同。[分流控制器](../src/official-dual-pdu/files/controller.lua) · [分流图标接入](../src/official-dual-pdu/files/advanced.htm)

## 2. 标明谁负责卸载

本例只读固件信息，控制器和模板均由 APK 追踪。安装、升级和卸载时只需让原厂 LuCI 重新发现控制器。将这个脚本保存在插件目录。

```sh
cat > "$app/refresh-menu" <<'SH'
#!/bin/sh
set -eu
module=luci.controller.nradio_adv.nrstatusdemo
hex=$(printf '%s' "$module" | hexdump -ve '1/1 "%02X"')
rm -f /tmp/luci-indexcache "/tmp/luci-modulecache/$hex"
SH
chmod +x "$app/refresh-menu"
```

插件开始写数据或改变运行状态时，对照下表增加相应的包脚本。商店、原厂应用中心和命令行都可能发起卸载，所以实际清理应放在 APK 生命周期里。

| 插件行为 | 卸载时怎么做 |
| --- | --- |
| 只有页面、翻译、图标 | 交给 APK 移除归档中的文件，按需清理本插件的菜单缓存。 |
| 有服务、定时任务、热插拔或异步下载 | 在 `pre-deinstall` 停服务、禁止新任务，等待已有写入退出。此时包内辅助程序仍可使用。 |
| 修改 DNS、防火墙、路由或其他应用配置 | 启用时记录原值及自己写入的值。卸载时只撤销仍由本插件控制的改动，保留用户随后做的修改。恢复失败时留下可重试的记录。 |
| 有内核程序、数据文件或缓存 | 按实际安装位置检查闪存、内存和下载缓存。用 `post-deinstall` 清理插件专属文件；共用目录按确切文件归属处理。重复执行时能处理文件已不存在的情况。 |
| 有用户订阅、规则或其他有价值的数据 | 先决定保留还是删除。在清单的 `removeNotice` 写明数据范围和备份方法，确保卸载预览与实际行为一致。 |
| 引用第三方包或共享依赖 | 优先验证上游卸载脚本。由 APK 解析仍被依赖的包；例如分流插件卸载后，设备的 `ip-full` 继续提供路由命令。 |

把清理脚本通过 `--script "pre-deinstall:$app/pre-deinstall"` 和 `--script "post-deinstall:$app/post-deinstall"` 放进 APK。脚本应在普通升级时保留用户数据。上架清单只存用于展示的文字和包元数据，路由器不执行清单里的脚本。[分流卸载前恢复](../src/official-dual-pdu/pkg/prerm) · [卸载后收尾](../src/official-dual-pdu/pkg/postrm) · [OpenClash 临时备份处理](../src/official-apk-manager/files/store-hook)

## 3. 构建并验签

下面生成一次性开发密钥，在仓库外暂存测试产物。正式发布由维护者处理仓库签名。

```sh
: "${SDK:?请先设置 SDK 的绝对路径}"
apk="$SDK/staging_dir/host/bin/apk"
work=$(mktemp -d)
mkdir -p "$work/keys"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$work/dev.pem"
openssl pkey -in "$work/dev.pem" -pubout -out "$work/keys/dev-public.pem"
stage="$work/root"
install -Dm644 "$app/files/controller.lua" "$stage/usr/lib/lua/luci/controller/nradio_adv/nrstatusdemo.lua"
install -Dm644 "$app/files/view.htm" "$stage/usr/lib/lua/luci/view/nrstatusdemo.htm"
pkg=luci-app-nradio-status-example
version=0.1.0-r1
out="$work/$pkg-$version.apk"
fakeroot "$apk" mkpkg --files "$stage" --output "$out" --sign-key "$work/dev.pem" \
    -I "name:$pkg" -I "version:$version" -I arch:aarch64_cortex-a53 \
    -I "description:C2000MAX firmware information" -I "maintainer:Example developer" \
    -I "depends:luci-base luci-lib-nixio busybox" \
    --script "post-install:$app/refresh-menu" --script "post-upgrade:$app/refresh-menu" \
    --script "post-deinstall:$app/refresh-menu"
"$apk" --keys-dir "$work/keys" verify "$out"
sha256sum "$out"
```

## 4. 在原厂测试环境走完生命周期

把上一步的 APK 和开发公钥放到测试镜像的 `/tmp/plugin-test/` 和 `/tmp/plugin-test/keys/`。以下命令在该镜像内运行。若 APK 另有依赖，应先准备可用的签名依赖源。记录实际使用的固件、版本和结果。

```sh
pkg=luci-app-nradio-status-example
apk --keys-dir /tmp/plugin-test/keys add "/tmp/plugin-test/$pkg-0.1.0-r1.apk"
apk info -L "$pkg"
# 登录后打开 /cgi-bin/luci/nradioadv/system/nrstatusdemo，核对页面与 /etc/openwrt_release。
apk del --simulate "$pkg"
apk del "$pkg"
test ! -e /usr/lib/lua/luci/controller/nradio_adv/nrstatusdemo.lua
test ! -e /usr/lib/lua/luci/view/nrstatusdemo.htm
```

随后重装，构建一个更高版本并做原位升级，再卸载。确认「更多」菜单移除，应用能重新安装。对于有状态的插件，还要测试已启用、已停用、手动改过共享配置、装有另一款共用依赖的应用等情形。把卸载预览、关键路径前后对照和保留数据的验证结果附在 PR 里。带有凭据或订阅链接的测试输出应先脱敏。

提交源码、申请上架和发布者的操作见[贡献指南](../CONTRIBUTING.md)。
