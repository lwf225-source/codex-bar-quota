# 上游来源

本项目基于 [steipete/CodexBar](https://github.com/steipete/CodexBar) 的
`cc8da27cec92029a6435bfee4a703a719290234e` 版本（2026-07-21）开发，
并保留原 MIT 许可证。

保留的上游能力：

- macOS 菜单栏后台应用基础
- WidgetKit 扩展和 App Group 快照
- Codex 额度读取
- Codex 本机会话 Token 扫描器

本项目自行完成的精简和改造：

- 只支持 Codex
- 中文桌面小组件
- 今日、近 7 天、近 30 天 Token 汇总
- 账户数据缺少今日桶时，仅用本机会话补今日值
- 顶部图标可隐藏，后台刷新继续运行
- 删除其他服务商、设置页、图表、Cookie、钥匙串、通用 CLI、Sparkle 和发布站点

因此它不是未经修改的 GitHub 项目，而是以 CodexBar 的成熟解析逻辑为基础，
围绕 Codex 单一桌面小组件需求重新裁剪的本地版本。历史版本中的 Kimi 实现也参考过同一上游，现已移除。
