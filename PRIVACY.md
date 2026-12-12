# Privacy and data flow

Sidegleam runs locally on macOS without an account, telemetry, an update service or analytics. The application is not sandboxed. Protect your Mac user account and backups. Demo uses synthetic data and never opens personal stores, contacts providers, requests permissions or looks for credentials. Developer rendering writes only synthetic images.

## Personal workspace

- The overview reads local snapshots. Watchlists, daily bars, earnings, feeds, saved stories, local tasks, copied reminders, alert rules and history are ordinary JSON files in `~/Library/Application Support/Sidegleam/`. These files and exported JSON are readable by software with access to them. Preferences use the Sidegleam defaults domain. No automatic import, credentials from the environment, shell commands or CLI fallbacks.
- Markets import reads a file you select. Only symbol, share count and per-share cost are retained after confirmation. Imports support a flat array or `sessions[].stocks[]`. Files over 2 MB, duplicate symbols and lists over 100 rows are rejected. Earnings import uses a separate [format](docs/Earnings.md).
- Markets sends tickers, optional exchange and an Authorization header to api.twelvedata.com on refresh. Share counts and costs stay local. Optional 30-minute refresh applies only to this session. Earnings sends confirmed symbols to the same service with the same key. Check [provider terms](https://twelvedata.com/terms) and your plan for permitted display, retention, fees and exchange restrictions. No market data is included with the source release.
- News requests only public HTTPS feed URLs you add and refresh. Addresses and snippets are cached in plain text. Do not use private feed URLs or paths containing tokens. Opening a story launches your browser, which may follow third-party links and use its own cookies.
- AI is optional. Prepare a single article summary, inspect its exact body, then choose Send. The selected endpoint receives the title, source name, optional publication date, snippet, system instruction, model settings and your key. Check provider retention, charges and rights to share content. Summaries are temporary. No model runs automatically, and no secondary provider receives a failed request.
- Provider requests use ephemeral HTTPS sessions without cookie storage, credential storage or redirects. Servers can observe your IP address and request times. Already transmitted information cannot be recalled.
- Apple Reminders requires Connect even with an existing macOS grant. Copying a reminder creates an independent local record. Changing completion requires separate write consent. Disconnect clears in-memory access. System permission can be revoked in System Settings. Apple may sync changes according to your account settings.
- Price notifications are optional and may expose symbol and price on the lock screen. Use macOS notification settings to hide previews. No separate background agent runs.

## Removing data

Use the key removal controls in Markets and in News for each configured AI endpoint. The Keychain service is `io.github.xxxxxthhh.sidegleam.providers`. Changing the endpoint selects a different Keychain item. Rebuilding a locally signed app may prompt macOS to reconfirm Keychain access. Quit the app before removing its data directory. Remove exports, preferences, backups and delivered notifications separately as needed. Removing the app does not remove any of those records or revert changes to Apple Reminders.

## 简体中文

演示模式只使用合成数据。进入个人空间后，本机的持仓、行情、财报、资讯、任务和预警以普通 JSON 保存，目录为 `~/Library/Application Support/Sidegleam/`。应用没有启用沙盒，导出文件和备份也需要自行保护。不会自动迁入旧数据或读取环境密钥。

行情刷新向 Twelve Data 发送标的、交易所和密钥，财报请求须另行确认。持仓数量和成本留在本机。可选定时刷新限本次个人会话。订阅仅支持公开 HTTPS 源，网址和内容会以明文缓存，请勿输入令牌。可选 AI 摘要只在预览并确认后发送所选新闻的标题、来源、日期、摘录、模型设置和指令。没有自动后备服务。请核对服务条款、授权、费用和保存期限。

Apple 提醒事项需主动连接，写回需另行允许，复制出的本地任务独立保存。系统通知可能在锁屏展示标的和价格。退出应用前可分别在行情和各 AI 接口设置里删除钥匙串密钥。退出后可自行移除数据目录、导出和备份。卸载应用不会自动清除这些记录，也不会撤销已写回的提醒事项。
