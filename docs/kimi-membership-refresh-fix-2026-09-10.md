# Kimi 会员额度未更新修复记录

日期：2026-09-10。最终版本：`0.47.34 (166)`。

## 现场证据

- 当前运行的 `/Applications/CodexBar.app` 是 `0.47.28 (160)`，未包含 schema 3 来源状态和增量刷新修复。
- 22:51 生成的快照中，Kimi Code 周额度和 5 小时额度更新时间均为 2026-09-10 22:51；会员共享池更新时间仍为 2026-08-26 10:35。因此本次未更新的是“本月剩余”，Kimi Code 本身仍在刷新。
- Kimi 3.2.6 的 `token-store.json` 已改为 `safeStorage.v1` 加密封装，不再包含旧版明文 `tokens.access_token` 结构。项目不会尝试解密，也不会增加钥匙串访问。
- macOS 辅助功能授权当前有效；会员额度仍可在 Kimi 正在显示“我的额度”页时，通过现有只读页面解析回退更新。
- Kimi 3.2.6 当前额度页已迁移到 `kimi.com/settings/subscription?tab=quota`，旧代码只接受 `/membership/subscription`。
- Kimi 窗口同时包含很长的 Agent 对话树。旧代码使用深度优先遍历，会先进入上千节点的对话区，并在 600 节点上限前停止，无法到达同层的额度页。

## 代码修复

- `KimiDesktopCredentialStore` 区分可用明文令牌、`safeStorage.v1` 加密凭据和不可用凭据。
- 遇到加密凭据时先尝试只读解析 Kimi“我的额度”页；页面不可见时返回明确的可操作错误，不再静默保留旧值。
- 额度页校验同时支持旧路径和新版 `settings/subscription?tab=quota`，并严格限制为 `kimi.com` 域名和 `quota` 标签。
- 页面入口改用广度优先遍历，先检查浅层网页节点，避免被无关的长对话树耗尽节点预算。
- Kimi 缓存超过 15 分钟、来源状态失效或刷新失败时，组件和菜单都不再显示旧的百分比、进度条与重置时间；快照中的对应 Kimi 数值也会清除，只保留无数值的过期提示。
- 来源状态写入 `credentialEncrypted` 脱敏错误码，旧会员值保留但标记为过期；菜单显示“请打开 Kimi『我的额度』页后立即刷新”。
- 不读取浏览器/Electron Cookie，不调用钥匙串，不输出或保存解密后的凭据。

## 最终验证

- `make test` 通过 86 项测试，`make check` 报告 0 个格式和 lint 问题。
- `make package` 成功生成并验证本地签名包；`/Applications/CodexBar.app` 已更新为 `0.47.33 (165)`，主应用和 Widget 扩展的深度签名验证通过。
- 真实 App Group 快照于 2026-09-10 23:27:54 更新：会员已用 `20.46%`、剩余 `79.54%`、重置时间为 2026-09-23 本地时间，状态 `available`，来源 `kimiMembershipPage`。
- PluginKit 已注册 `com.steipete.codexbar.widget(0.47.34)`；WidgetKit 在刷新后成功生成 `CodexBarUsageWidget` 的 `systemMedium` 时间线。
- `0.47.34 (166)` 安装后，WidgetKit 已重新加载 `CodexBarUsageWidget` 时间线；Kimi 数据正常时仍显示当前数值，过期时只显示“额度数据已过期，等待刷新”。
