# 维护软件商店

管理器 1.5.0-r1 起支持从本仓库同步应用。用户在「软件包管理 → 软件商店」点击「刷新应用列表」后生效。首次使用可看到管理器内置的应用，断网时可以继续使用最近一次同步成功的清单。

## 上架与更新

1. 在适配的原厂系统验证安装、打开和卸载。确认 APK 内的包名、版本、LuCI 入口及依赖可用。仓库自建应用按[发布流程](releases.md)保存版本。第三方应用可以使用作者发布的版本固定 HTTPS 下载地址。
2. 编辑 [catalog/apps.json](../catalog/apps.json)，将顶层 `revision` 加一。在 `apps` 数组中新增记录或更新已有记录。数组顺序即商店展示顺序。每个包名只占一行，更新时沿用包名并填写新的版本、下载地址及整包 SHA-256。自建包重新打包时递增 APK 修订号。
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
| `url`、`sha256` | 固定版本的 APK 下载地址、原文件的 64 位十六进制 SHA-256 |
| `route` | LuCI 相对入口，例如 `admin/services/openclash` |
| `status` | 上架用 `active`，暂停安装和更新用 `maintenance` |
| `maintenanceReason` | 维护时必填，页面向用户展示原因 |
| `removeNotice` | 可选，卸载预览显示的数据删除、备份提示 |
| `logo`、`assetApi` | 可选，管理器内的图标路径和 GitHub Release 资产 API 备用下载地址。省略图标时使用默认图标 |

## 暂停、下架和回退

维护中仍能打开和卸载已经安装的应用。恢复上架时将状态改回 `active`。永久下架时从数组删除该条目。设备刷新后移除卡片，已经安装的软件继续保留，可通过「已安装」或登记该应用的原厂应用中心管理。

每次变更都递增 `revision` 并重新签署清单。需要恢复某一历史列表时，把那一版的条目复制到新的修订号重新发布。设备拒绝较早修订、同一修订的内容冲突和验签失败的下载。APK 自身版本与清单修订号独立；应用更新只对较新版本显示更新按钮。
