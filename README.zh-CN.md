# Sidegleam

**抬眼看一眼，接着做手上的事。**

[English](README.md) · 简体中文 · [开发记录](docs/STATUS.md)

Sidegleam 是一款原生 macOS 信息看板，把行情、简报和每日待办放在视线一侧。可以在副屏常驻，也可以在 MacBook 上打开阅读。

![初光演示版的模拟行情、简报与待办](docs/assets/first-light-zh.png)

## 初光 · 0.1.0 预览版

本版为离线演示。所有价格和内容均为模拟数据，不接入实时行情、模型、账号或系统提醒事项。展示内容不构成投资建议。

- 点选六只样例股票，切换 21、63 或 252 个交易日样本。将指针移到图表上查看价格。
- 点击投资组合的箭头查看四笔持仓。以美元计价，浮动盈亏按当前股数和每股成本计算，年初至今涨幅用第一个样本模拟上年末收盘价。均未计入分红和费用。
- 打开新闻摘要、勾选待办、切换外观或界面语言。重新启动即可还原演示状态。

## 本地运行

需要 macOS 15 或更新版本，使用包含 Swift 6 和 macOS 15 或更新 SDK 的 Xcode 工具链。无需第三方依赖。

~~~sh
git clone https://github.com/xxxxxthhh/Sidegleam.git
cd Sidegleam
./scripts/build.sh
open build/Sidegleam.app
~~~

脚本只生成临时签名的本地应用，不安装、不公证，也不会关闭其他应用。使用窗口绿色按钮进入全屏。最小内容区为 1100 × 700 点。

## 开发与验证

运行 `swift test` 执行单测。运行 `./scripts/check.sh` 执行测试、打包、签名校验，以及中英文两种尺寸的离屏渲染。预览图输出至 `build/previews/`。参阅[工程约定](AGENTS.md)、[迁移台账](docs/MIGRATION.md)、[架构决策](docs/decisions/0001-first-light.md)和[变更记录](CHANGELOG.md)。

## 隐私与许可

演示状态只保留在内存里。运行看板无需配置外部源、访问钥匙串、读取用户文档、执行命令或请求模型。显式运行开发者渲染命令时，只向指定目录写入合成截图。

采用 [Apache-2.0](LICENSE) 许可，涵盖项目代码和原创资产。公司名称与股票代码仅用于标识演示标的。
