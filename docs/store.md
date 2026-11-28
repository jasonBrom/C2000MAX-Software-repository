# 维护软件商店

管理器 1.5.0-r1 起支持从本仓库同步应用。用户在「软件包管理 → 软件商店」点击「检查更新」（旧版为「刷新应用列表」）后生效。首次使用可看到管理器内置的应用，断网时可以继续使用最近一次同步成功的清单。

## 在设备上更新

1.7.0-r1 起，「检查更新」会核对管理器和已安装商店插件的 APK 版本。管理器有新版时，点击「更新管理器」。插件有新版时，点击对应卡片的「更新至 …」。预览依赖后确认。管理器更新成功后页面会重新载入，固件原厂应用中心继续管理已登记应用的卸载。

检查时尝试获取 GitHub 主分支提交号，从用户选择的提供商读取该提交的签名清单。GitHub 提交查询不可用时使用所选线路的分支清单，此时可见版本取决于节点缓存。

[Mo 插件库的 C2000MAX 适配记录](mo-compatibility.md)列出原作者、原包名及适配状态。

## 上架与更新

1. 在适配的原厂系统验证安装、打开和卸载。确认 APK 内的包名、版本、LuCI 入口及依赖可用。仓库自建应用按[发布流程](releases.md)保存版本。第三方应用可以使用作者发布的版本固定 HTTPS 下载地址。
2. 编辑 [catalog/apps.json](../catalog/apps.json)，将顶层 `revision` 加一。在 `apps` 数组中新增记录或更新已有记录。数组顺序即商店展示顺序。每个包名只占一行，更新时沿用包名并填写新的版本、下载地址及整包 SHA-256。自建包重新打包时递增 APK 修订号。
   发布管理器时，先按发布流程写入新的版本目录和稳定索引，再将清单顶层的 `manager` 更新为该 APK 版本并递增 `revision`。构建器从版本目录取包并验签。旧版设备仍可读取同一清单中的插件。
3. 用 APK v3 和仓库发布私钥执行下方命令。构建器按原始 APK 校验 SHA-256、包名、版本和架构，生成签名索引、清单包及供人阅读的应用列表。如需离线构建，用一个或多个 `--archives 目录` 指定原始 APK 所在位置，文件名采用 `包名-版本.apk`。
4. 将 `catalog/apps.json`、`catalog/store-v1.apk` 和 `catalog/README.md` 一起提交到 `main`。CI 会验签并检查三份文件一致。用户刷新后就能看到改动。

```sh
APK="$SDK/staging_dir/host/bin/apk"
fakeroot python3 tools/store_catalog.py --apk "$APK" --build "$MANAGER_SIGN_KEY"
python3 tools/store_catalog.py --apk "$APK" --base origin/main
```

### 条目字段

| 字段 | 填写内容 |
| --- | --- |
| `pkg`、`version` | APK 内声明的 LuCI 应用包名与完整版本 |
| `title`、`description`、`publisher` | 页面名称、用途与发布者 |
| `author`、`homepage` | 可选，插件原作者或开发团队的署名，以及项目的 HTTPS 主页。转发上游插件时分别填写作者和发布者。未知的字段可以省略。 |
| `migrationSource` | 兼容迁移的来源库名称，例如 `Mo 的插件库`。适配并验证后填写，同时按原作填写 `author`；商店会显示「兼容迁移」。项目地址未经确认时省略 `homepage`。 |
| `url`、`sha256` | 固定版本的 APK 下载地址、原文件的 64 位十六进制 SHA-256 |
| `githubPath` | 可选，填写 GitHub 原始文件路径，格式为 `所有者/仓库/标签或提交/文件路径`。三个提供商均应能取得与 `sha256` 相符的同一文件。仅有 Release 资产的条目沿用 `url`。 |
| `route` | LuCI 相对入口，例如 `admin/services/openclash` |
| `status` | 上架用 `active`，暂停安装和更新用 `maintenance` |
| `maintenanceReason` | 维护时必填，页面向用户展示原因 |
| `removeNotice` | 必填。写明卸载会删除或保留哪些数据、是否需要备份。只读插件也应写明只移除入口和程序文件。 |
| `logo`、`assetApi` | 可选，管理器内的图标路径和 GitHub Release 资产 API 备用下载地址。省略图标时使用默认图标 |

## 暂停、下架和回退

维护中仍能打开和卸载已经安装的应用。恢复上架时将状态改回 `active`。永久下架时从数组删除该条目。设备刷新后移除卡片，已经安装的软件继续保留，可通过「已安装」或登记该应用的原厂应用中心管理。

每次变更都递增 `revision` 并重新签署清单。需要恢复某一历史列表时，把那一版的条目复制到新的修订号重新发布。设备拒绝较早修订、同一修订的内容冲突和验签失败的下载。APK 自身版本与清单修订号独立；应用更新只对较新版本显示更新按钮。

## 卸载行为

| 插件 | 卸载结果 |
| --- | --- |
| 双 PDU 分流 | 先关闭第二路，撤销插件管理的 USB、网络、DNS 和防火墙设置，再移除插件规则、备份和临时目录。恢复尚未完成时保留恢复记录。安装时加入系统的 `ip-full` 继续可用。需要保留规则时，先备份 `/etc/nradio-pdu/policy`。 |
| OpenClash | 卸载会删除订阅、配置和 Mihomo 内核。管理器同时清理本次卸载生成的临时副本与安装包缓存。已有的独立备份可继续保留。请在卸载前导出需要的订阅和配置。 |
| 软件包管理器 | 从原厂应用中心卸载。移除管理器自己的软件源选择、自定义源、CDN 偏好、签名清单缓存、安装包缓存和任务日志。如果 OpenClash 仍在使用管理器设置的加速地址，会恢复此前的地址。已另外安装的插件继续由 APK 或原厂应用中心管理。需要保留自定义源时，先在「管理软件源」复制地址。 |
| AdBlock Fast 原厂入口 | 这是单独构建的适配包，卸载会移除原厂页面和卡片的临时数据。此入口不直接删除过滤规则或停用其他包的服务；底层 AdBlock Fast 包是否一并移除，以 APK 的依赖预览为准。 |

新增应用时，把插件自己的卸载动作随 APK 一起打包，然后提交卸载预览文字与实测结果。[插件开发教程](plugin-development.md) · [提交候选应用](../CONTRIBUTING.md)

AdBlock Fast 原厂入口按独立 APK 分发，依赖 `luci-app-adblock-fast`。其安装包可从[原厂入口发布页](https://github.com/jasonBrom/C2000MAX-Software-repository/releases/tag/adblock-fast-card-1.0.1-r1)取得。

## 下载线路与 OpenClash 内核

软件包管理 1.6.0-r1 起，商店清单和带有 `githubPath` 的应用使用用户选择的线路。默认是 EdgeOne（`o-gcdn1.w8.hk`），另有 Cloudflare（jsDelivr 的 `testingcf.jsdelivr.net`）和 GitHub 直连（`raw.githubusercontent.com`）。弹窗显示路由器请求签名清单的 HTTPS 首字节时间。应用仍需通过 SHA-256 校验，安装依赖使用所选 APK 软件源。内置的双 PDU 与 ip-full 优先使用本机副本。

OpenClash 内核开关独立保存。开启后，原生 GitHub 地址代理使用回环地址适配 OpenClash 0.48.002 的 URL 拼接方式，将原始文件请求重定向到 EdgeOne。GitHub API 和 Release 请求保留上游地址。路由器的本地 HTTP 服务需监听 127.0.0.1:80。关闭开关或卸载管理器会恢复先前的设置。

一键操作根据 ARM64 架构、分支和 Smart 设置选择 Mihomo 内核。版本相同时复核配置，更新时校验压缩包并运行新内核检查版本，再替换文件。已运行的服务在替换后重启。小闪存模式将内核存入内存，设备重启后需要重新下载。使用独立 Oix 渠道的设备可在 OpenClash 原生更新页操作。

进度按下载、校验和安装阶段显示。下载响应带有文件长度时显示百分比，APK 安装时读取包管理器自身的进度。后台任务持续到完成，重新打开页面可以继续查看。

提供商图标来自 [EdgeOne](https://edgeone.ai/48.png) 和 [Cloudflare](https://www.cloudflare.com/favicon.ico)。
