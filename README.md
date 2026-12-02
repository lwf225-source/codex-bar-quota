# Codex 额度

一个显示 Codex 额度、Token 用量和 Antigravity 模型额度的 macOS 桌面小组件，支持大号和中号。

- 桌面显示本周剩余和重置时间。没有周窗口时显示本次额度。
- 顶部菜单提供账户返回的短周期额度、重置时间及可用重置次数。
- 今日、近 7 天、近 30 天和累计 Token；组件保留两位小数，顶部菜单显示完整整数。
- 后台每 5 分钟刷新，保留来源和更新时间；缺失数据展示为“—”，不以 0 或 100% 替代。
- Antigravity 显示前两个模型组的 5 小时及每周剩余额度。顶部菜单列出全部模型组和重置时间。

桌面组件的列宽、字级和间距参见[排版规范](docs/widget-design.md)。

0.48.0 已移除 Kimi 界面、后台请求、凭据读取和页面扫描；旧快照只迁移其中的 Codex 字段。

## 使用

使用 `make package` 生成本地签名的 `CodexBar.app`，或使用 `./Scripts/compile_and_run.sh` 打包并重启。
首次签名需要本机配置的 `CodexBar Local Signing` 身份；可通过 `CODEXBAR_SIGNING_IDENTITY` 指定其他已安装身份。

在桌面右键选择“编辑小组件”，找到“Codex 额度”，选择大号并添加。大号会展开 Antigravity 两个模型组各自的 5 小时和每周额度。已有中号可继续使用，添加大号后可按需移除原来的中号。主程序需在后台运行；菜单栏图标可隐藏，重新打开应用可恢复。

顶部菜单提供完整 Token 数字、可用重置次数、来源状态和手动刷新。若主程序已更新但小组件未更新，请检查日志中的“Widget 快照发布”结果；本机曾遇到共享容器写入被 macOS 权限阻止，需要为 CodexBar 授予完全磁盘访问权限并重新打开。

升级时还需结束旧的 `CodexBarWidget` 进程，重启脚本已包含这一步。小组件进程独立于主程序，曾在 app 替换后继续加载旧备份里的二进制。验收时应使用 `lsof -c CodexBarWidget -a -d txt` 核对实际加载路径，并确认新进程的时间线生成成功；磁盘版本号、快照写入成功或旧进程的刷新日志不能单独证明界面已升级。

## 数据口径

额度读取本机 Codex 的 `account/rateLimits/read`；Token 历史优先使用账户日汇总，缺少历史或今日桶时只按既有规则使用本地扫描器补齐。近 7 天和近 30 天为包含今日的本地自然日窗口。累计数据来自账户总量，不能从近 30 天外推。今日缺失说明当前来源没有可用的今日数据。

短周期不是每个账户都会返回，不假设它一定是 5 小时。Token 用量与订阅额度百分比是两种不同指标，不做等值换算。

Antigravity 额度通过 Google 官方 `agy`（1.1.11 或更新版本）的 `/usage` 获取。请使用同一个 Google 账号登录 CLI 和桌面端。完成登录后，小组件随后台刷新更新，桌面客户端可关闭。登录由 Google CLI 处理。

## 开发与验证

要求 macOS 14+ 和 Xcode。

```bash
make test
make check
make build
make package
```

测试使用离线数据。设置 `CODEXBAR_PREVIEW_DIR` 后运行布局测试，可导出单周、双窗口、缺失和过期状态的原生浅色／深色预览。

- `Sources/CodexBar`：AppKit 后台应用和菜单。
- `Sources/CodexBarCore`：Codex 额度、Token 聚合、扫描器与快照。
- `Sources/CodexBarWidget`：单个 WidgetKit 组件。
- `Tests/CodexBarTests`：解析、去重、刷新、兼容迁移及布局测试。

基于 MIT 开源项目 [steipete/CodexBar](https://github.com/steipete/CodexBar) 精简开发。
上游归属见 [UPSTREAM.md](UPSTREAM.md)，许可证见 [LICENSE](LICENSE)。
