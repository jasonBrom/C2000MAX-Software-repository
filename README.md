# C2000MAX 软件仓库

适用于鲲鹏 C2000MAX（HCMT7987-SNSD）原厂 **3.0.1.n0.c0**、OpenWrt 25.12、`aarch64_cortex-a53`。这里的 APK 供路由器后台安装。

## 安装双 PDU 分流

1. 下载[软件包管理器 1.9.10-r1](https://github.com/jasonBrom/C2000MAX-Software-repository/releases/download/apk-manager-1.9.10-r1/luci-app-nradio-apk-manager-1.9.10-r1.apk)，在路由器原厂「应用中心 → 手动安装／本地导入」上传。
2. 打开「软件包管理」，首次进入时选择软件源并阅读风险提示。进入「软件商店 → 双 PDU 分流」，查看依赖预览后确认安装。
3. 原厂预装 `ip-tiny` 时，预览将列出删除 `ip-tiny`、安装 `ip-full` 和双 PDU 分流。管理器内置这两个 APK，缺少在线索引也可完成这项安装。若其他已装软件明确依赖 `ip-tiny`，请按预览提示处理冲突。
4. 安装后点「打开」配置第二路。通过此商店安装的分流插件可在同一卡片卸载。由原厂应用中心登记的旧安装，请通过卡片上的链接前往原厂应用中心卸载。卸载会移除分流配置，保留路由命令 `ip-full`。

已具备 `ip-full` 的设备也可下载[独立双 PDU 分流 1.7.2-r1](https://github.com/jasonBrom/C2000MAX-Software-repository/releases/download/dual-pdu-1.7.2-r1/luci-app-nradio-dual-pdu-1.7.2-r1.apk)。[手动安装与验签](docs/dual-pdu-manual.txt)。

## 商店应用

[查看应用、作者与项目主页](catalog/README.md) · [上架、暂停与下架](docs/store.md)。在管理器中打开「软件商店 → 检查更新」即可取得新清单。

1.6.0-r1 及更早的管理器首次升级请使用上方 APK。升级后可在「软件商店 → 检查更新」查看管理器和已上架插件的新版本，预览变更后确认更新。

商店默认从 EdgeOne 下载，点击提供商可查看路由器实测延迟并切换线路。安装 OpenClash 后，可在应用卡片或 OpenClash 首页开启 EdgeOne 下载加速，再点击「一键下载 / 更新内核」。安装和更新进度可在刷新页面后继续查看。

## 目录和版本

| 路径 | 用途 |
| --- | --- |
| [catalog/apps.json](catalog/apps.json) | 商店应用、版本、上架状态与展示顺序 |
| [catalog/stable.json](catalog/stable.json) | 各插件当前稳定版、适配固件、下载地址和 SHA-256 |
| [packages](packages) | 按固件、架构、插件、APK 版本保存不可覆盖的安装包及发布说明 |
| [keys](keys) · [SHA256SUMS](SHA256SUMS) | 分流插件和管理器的验签公钥及文件校验值。AdBlock Fast 原厂入口使用管理器公钥 |
| [src](src) · [build-inputs](build-inputs) | 插件源码、签名索引和管理器内置依赖的构建输入 |
| [tools](tools) | 生成目录、核对签名及构建管理器 |

每个插件独立使用 `主版本.次版本.修订版本-r打包修订`。功能版本与 APK 打包修订分别递增。标签格式为 `插件ID-完整版本`，例如 `dual-pdu-1.7.0-r1`，与 GitHub Release 一一对应。历史下载地址保留原文件。应用清单独立递增修订号，用户刷新即可同步。

维护流程和构建命令见[发布指南](docs/releases.md)。

## 开发和贡献

从零开发 LuCI 页面、构建测试 APK、编写卸载脚本，可按[插件开发教程](docs/plugin-development.md)操作。提交自建插件或推荐第三方应用，请参阅[贡献与 PR 指南](CONTRIBUTING.md)。各插件卸载会删除或保留的数据见[卸载行为](docs/store.md#卸载行为)。
