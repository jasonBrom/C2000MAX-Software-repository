# 向 C2000MAX 软件仓库提交插件

支持目标为鲲鹏 C2000MAX（HCMT7987-SNSD）原厂 `3.0.1.n0.c0`、OpenWrt 25.12、`aarch64_cortex-a53`。第一次写插件，可以先跟着[插件开发教程](docs/plugin-development.md)构建一个能在原厂页面打开、卸载后能重新安装的示例。

## 提交什么

| 你的改动 | PR 内容 |
| --- | --- |
| 开发或修改自建插件 | 在 `src/<插件ID>/` 提交源码、构建入口和插件说明。写清依赖、LuCI 路由、运行时创建的数据和卸载行为。只有源码的 PR 也可以先提交。 |
| 推荐或更新上游插件 | 在 `submissions/<APK包名>.json` 放一条候选记录，可参考[当前应用条目](catalog/apps.json)。提供作者、主页、固定版本下载地址、实际 APK 的 SHA-256、入口和卸载说明。 |
| 自建插件也要上架 | 源码与候选记录可以放在同一 PR。若正式安装包待维护者构建，先提交源码，在 PR 描述中提供预期包名和上架信息，待最终签名后补齐下载地址和摘要。 |

候选文件的内容是一个应用对象，格式与 `catalog/apps.json` 的 `apps` 数组中的单项相同。文件名使用包名，例如 `submissions/luci-app-example.json`。发布者处理前，设备继续使用当前已签名的商店清单。[字段、维护状态和 CDN 路径](docs/store.md)

## 开分支、验证、发 PR

1. 在 GitHub 上 Fork [主仓库](https://github.com/jasonBrom/C2000MAX-Software-repository)，复制自己 Fork 的克隆地址。以下命令用双 PDU 之外的新插件 `status-example` 举例。

   ```sh
   git clone "https://github.com/<你的账号>/C2000MAX-Software-repository.git"
   cd C2000MAX-Software-repository
   git remote add upstream https://github.com/jasonBrom/C2000MAX-Software-repository.git
   git fetch upstream main
   git switch -c add/status-example upstream/main
   ```

2. 完成开发和原厂测试。提交第三方应用时，先下载作者对应版本的原始 APK，使用 `sha256sum 文件名.apk` 计算整包摘要。运行 `mkdir -p submissions`，将填写好的单项 JSON 保存到该目录。若提供 `githubPath`，需确认从加速线路下载的文件也具有同一摘要。

3. 按本次内容执行检查。候选记录检查只需 Python；完整清单验签另需 APK v3。CI 会验证每个候选文件和仓库当前发布的目录、签名清单。

   ```sh
   python3 tools/catalog.py --base upstream/main
   # 本次提交包含这个候选文件时执行
   python3 tools/store_catalog.py --check-entry submissions/luci-app-nradio-status-example.json
   git diff --check
   ```

4. 用 `git add` 选择此次修改的源码或候选文件。例如源码 PR 可执行下方命令。推送后，在 GitHub 创建 Pull Request，目标选择 `jasonBrom/C2000MAX-Software-repository` 的 `main`。

   ```sh
   git add src/status-example
   git commit -m "Add stock firmware status page"
   git push -u origin add/status-example
   ```

   仅推荐上游应用时，将 `git add src/status-example` 换成 `git add submissions/<APK包名>.json`。

5. PR 描述写明包名、版本、来源、适配固件和设备上的打开路径。列出首次安装、升级、卸载及重装的实测结果，尤其说明会删除哪些用户数据、哪些共享设置或程序会保留。界面改动附截图；网络插件附恢复路由、DNS 或防火墙的前后对照。开发和签名私钥由各自持有人保管。

## 维护者如何发布

1. 复核来源、依赖、卸载脚本和测试结果。自建包构建并签名后，向 `packages/<固件>/<架构>/<插件ID>/<版本>/` 添加 APK 与 `release.json`，更新稳定目录及校验文件。已发布 APK 的改动使用新版本。
2. 对照最终 APK 复核候选条目的版本、架构、下载地址与哈希，将记录合入 `catalog/apps.json`，递增 `revision`。若使用了 `submissions/` 候选文件，发布时移除对应记录。
3. 依照[发布指南](docs/releases.md)和[应用维护说明](docs/store.md)生成并验证签名清单，发布标签和 Release。设备在「检查更新」后获取新版。普通贡献者完成源码或候选 PR 即可参与，全程无需仓库签名私钥。
