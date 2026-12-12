# Sidegleam · 侧光

**抬眼看一眼，接着做手上的事。**

[English](README.md) · 简体中文 · [发布版本](https://github.com/xxxxxthhh/Sidegleam/releases/latest) · [隐私说明](PRIVACY.md)

一款适合放在副屏或 MacBook 上的原生 macOS 看板。打开总览就能看到自选行情、持仓、新闻和待办。首次启动即可离线体验，无需 Sidegleam 账号，无分析追踪，不附带 API 密钥。

![离线演示中的模拟行情、新闻与待办](docs/assets/demo-zh.png)

## 开始使用

1.0 是**源码发布版**。需要 macOS 15 或更新系统，以及包含 Swift 6 和 macOS 15 或更新 SDK 的 Xcode。没有第三方依赖。

~~~sh
git clone --branch v1.0.0 --depth 1 https://github.com/xxxxxthhh/Sidegleam.git
cd Sidegleam
./scripts/build.sh
open build/Sidegleam.app
~~~

也可以解压[源码包](https://github.com/xxxxxthhh/Sidegleam/releases/tag/v1.0.0)，进入目录后执行最后两条命令。构建脚本会生成本地临时签名的应用，可手动拖入「应用程序」。本次未提供 Developer ID 签名或 Apple 公证的二进制安装包。

## 配置个人空间

点击「个人空间」并确认。总览读取本地快照。按 ⌘1–7 切换页面，设置菜单可调整外观、强调色、紧凑导航、全屏和窗口所在的显示器。最小内容区为 1100 × 700 点。每次启动都从演示页开始。

| 页面 | 从这里开始 |
| --- | --- |
| [行情](docs/Markets.md) | 添加 AAPL 等代码。零股仅关注，负数表示空头。保存自己的 Twelve Data 密钥后可刷新日线。 |
| [组合](docs/Portfolio.md) | 按报价币种输入每股成本，查看按币种分组的市值、总敞口、权重和基于当前持仓的模拟收益。 |
| [资讯](docs/News.md) | 添加公开 HTTPS RSS 或 Atom 地址并刷新。可选 AI 摘要在发送前展示完整请求正文。 |
| [财报](docs/Earnings.md) | 手动添加、加载虚构样例、导入 JSON 或确认从 Twelve Data 获取，对比预期、实际与修订记录。 |
| [待办](docs/Tasks.md) | 创建本地任务。Apple 提醒事项需要主动连接，写回完成状态需单独同意。 |
| [预警](docs/Alerts.md) | 设置收盘价突破或单日涨跌幅，查看本地记录，设置静默时段或开启系统通知。 |

在行情页选择「导入」，可预览本地 JSON 数组，例如 `[{"symbol":"AAPL","shares":2,"cost":120}]`，也可读取旧版 sessions 中的股票列表。只提取代码、股数和每股成本，确认后仅新增标的，已有项目保持不变。导出文件包含私人持仓。

![个人行情页示例，全部使用合成数据](docs/assets/markets-zh.png)

## 数据边界

日线可能延迟或尚未收盘。交易日历支持纽约和多伦多。模拟收益不含历史交易、费用和分红。预警仅在个人空间活动时检查。可选的 30 分钟刷新会在退出个人空间时关闭。应用不提供投资建议或交易执行。

数据服务需自备订阅，使用前请核对 [Twelve Data 条款](https://twelvedata.com/terms)、订阅源授权和模型服务条款。项目不授予第三方数据的再分发权。详见[隐私与存储](PRIVACY.md)和[安全反馈](SECURITY.md)。

## 开发

运行 `swift test` 执行测试，或运行 `./scripts/check.sh` 完成测试、打包、签名校验和双语渲染。另见[参与贡献](CONTRIBUTING.md)、[工程记录](docs/STATUS.md)、[迁移清单](docs/MIGRATION.md)和[更新日志](CHANGELOG.md)。

项目代码和原创素材采用 [Apache-2.0](LICENSE)。看板截图均为合成数据。
