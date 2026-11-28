# Mo 插件库的 C2000MAX 适配记录

截至 2026-11-28，Mo 插件库为 C2000MAX 列出了 4 个插件 APK，旧系统清单另有 12 个仅提供 IPK 的插件。客户端 `nradio-store` 单独计数。

原版客户端 `3.2.64` 在隔离环境中成功读取清单。使用客户端尝试下载「首页增强」时，原站返回“设备机型校验失败，请确认设备型号后重试”。以下 16 项均待取得作者提供或授权使用的包后验证。新系统一栏表示原站列出的 APK 版本。

| 插件 | 原作者 | 原包名 | 旧版 IPK | 新系统 APK |
| --- | --- | --- | --- | --- |
| 首页增强 | Mo | `nradio-homeplus` | `1.16.2` | `1.16.2` |
| 主题创意工坊2.0 | Mo | `nradio-themestudio` | `2.2.3` | `2.2.3` |
| 个人知识库 | 天唐飞星 | `weknora-mgr` | `0.1.21` | 仅旧版，原站未标支持 MAX |
| 风扇控制面板 | 暖夕 | `fan-control` | `2.6.9` | 仅旧版，待移植 |
| WiFi答题认证 | 暖夕 | `luci-app-answerauth` | `1.4.0` | 仅旧版，待移植 |
| 应用过滤-免费版 | Mo | `nradio-oaf` | `2.12.1` | `2.12.1` |
| 流量监控 | LbetweenS | `nradio-traffic-monitor` | `1.0.1` | 仅旧版，原站未标支持 MAX |
| AirConnec音箱 | 六哥哥 | `nradio-airconnect` | `1.1.0-2` | 仅旧版，待移植 |
| 系统监控 | 六哥哥 | `nradio-stats` | `1.1.6-6` | 仅旧版，待移植 |
| FRP 内网穿透 (frpc) for C2000MAX / | mortal | `nradio-frp` | `1.2.6` | 仅旧版，待移植 |
| 温度监测 | 六哥哥 | `nradio-temp` | `1.1.6-6` | 仅旧版，待移植 |
| 青山构想，张导铸造 | Mo | `luci-app-cpe-qos` | `2.4.8-1` | 仅旧版，待移植 |
| 美化版WEBUI | Yujishuo | `nrwebui` | `1.1` | 仅旧版，待移植 |
| AI域名解析 | 马到成功 | `luci-app-appwatch` | `5.25.0` | 仅旧版，待移植 |
| 增强WebUI | 白给长 | `luci-app-nradio-nui` | `1.2.0-25` | `1.2.0-r25` |
| 终端管理 | 天唐飞星 | `terminalmgr` | `1.0.18` | 仅旧版，待移植 |

完成适配时记录原包摘要、作者、可用依赖、入口和卸载结果。通过验证的迁移包才进入签名清单；商店显示「兼容迁移」和原作者，项目主页以可核实的作者项目地址为准。

原站机型清单可按系统查询。[原厂 3.0.1 的 APK 列表](https://nradio-store.itmowei.cn/api/v1/device/hello?model=NRadio_C2000MAX&arch=aarch64_cortex-a53&nros=3.0.1.n0.c0&pm=apk&all=1) · [旧版 IPK 列表](https://nradio-store.itmowei.cn/api/v1/device/hello?model=NRadio_C2000MAX&arch=aarch64_cortex-a53&nros=2.3.9&pm=opkg&all=1)
