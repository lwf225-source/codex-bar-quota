# CodexBar 完整代码审查与优化路线

审查日期：2026-09-05。范围：当前工作目录的 25 个 Swift 源文件（7,762 行）、9 个测试文件（1,323 行）、全部构建/检查脚本、SwiftPM 与 Xcode 配置、项目说明。没有 CodeGraph 索引，使用逐模块源码审查、离线复现和构建验证。没有修改业务代码、访问真实账户、运行真实 provider 探测、访问钥匙串或安装/启动新应用。

结论：项目已有可用的精简结构，主要问题是**失败状态与成功数据混在一起、数据来源约束不够严格、扫描器增量缓存有正确性漏洞、测试没有覆盖多来源刷新与真实交付边界**。适合渐进修复，不需要整体重写。

## 本次验证

| 检查 | 结果 | 证明范围 |
| --- | --- | --- |
| `make test` | 51 项测试 / 9 个 suite 通过 | 现有测试覆盖的行为 |
| `make check` | 0 格式问题、0 lint 违规；parser hash 一致 | 活动代码规范与已有脚本静态检查；Vendored 不参加 SwiftLint |
| `make build` | 主应用及 SwiftPM Widget target 通过 | SwiftPM Release 编译 |
| Xcode 扩展独立构建 | `CODE_SIGNING_ALLOWED=NO`，全新 `.build/audit-xcode-widget` 目录，BUILD SUCCEEDED | 真正的 Xcode 扩展编译，不包含签名、系统注册、桌面实机效果 |
| 定向离线复现 | 见以下发现 | 使用假 CLI、合成 JSON/JSONL 和临时快照，未读取真实账号/会话 |
| Git 基线 | HEAD 尚无提交，当前项目文件均未跟踪 | 目前没有可用于回滚/比较的已提交源码基线 |

完整的源文件 SHA-256 清单见同目录 `code-audit-2026-09-05-manifest.txt`。Xcode 构建日志位于 `/tmp/codexbar-audit-xcode-build.log`。临时复现路径列于文末。

P1：应优先修复，可能阻断刷新或造成主要统计遗漏。P2：可达的正确性、状态表达或交付问题。P3：维护与验证债务。优先级表示建议修复顺序，不表示已在真实账号上观察到事故。

## 确定的代码问题

### F01 · P1 · 多数据源刷新只做了并发请求，没有完成独立合并

位置：`Sources/CodexBar/CodexBarApp.swift:266`、`:281`、`:301`。

- 首次启动没有历史快照且 Codex 失败时，局部 `snapshot` 为 nil；即使 Kimi 成功，`snapshot?.replacingKimiCode(...)` 仍为 nil，最终无法保存或显示 Kimi。
- Codex 成功时创建的新快照不带 Kimi 字段。随后 Kimi Code 或会员请求抛错，对应 catch 没有合回历史数据，旧 Kimi 值会丢失；界面却可能声称“已保留上次数据”。
- 所有请求结束后才发布，慢来源也会推迟其他已完成来源的显示。

证据：可直接沿当前控制流确认；现有测试没有覆盖 AppDelegate 的刷新编排。

修复：每个来源拥有独立的成功值和状态；成功更新自己的值，暂时失败保留自己的旧值并标旧，明确失效才清除。把合并提取成可注入、可测试的协调器，让 Kimi 成功不依赖 Codex 是否曾成功。

验收：无旧快照 + Codex 失败 + Kimi 成功仍显示 Kimi；旧 Kimi + Codex 成功 + Kimi 网络失败仍保留旧 Kimi；三个来源任意成功/失败组合均有明确结果。

### F02 · P1 · Codex 子进程超时与取消不能保证返回

位置：`Sources/CodexBarCore/CodexAppServerClient.swift:121`、`:193`、`:201`、`:349`。

任务组中的工作任务同步阻塞读取管道/等待进程退出。超时只发送 SIGTERM；进程忽略信号时仍等自然退出。取消会使 timeout sleeper 直接抛错，其后的 `state.terminate()` 不再执行；任务组退出又需要等待阻塞任务结束。

离线复现：假 CLI 忽略 SIGTERM 并在约两秒后退出。配置 100ms 超时，实际约 2.084 秒返回；100ms 发起取消，实际约 2.568 秒才结束。若进程一直存活，可无限等待。结合 AppDelegate 的 `isRefreshing` 门闩，后续定时/手动刷新都会被挡住。

修复：独立管理进程生命周期，增加 cancellation handler、一次性完成状态、有限宽限期后的强制回收和有界的管道清理。不能仅把 timeout 数字调小。阻塞 IO 应离开 Swift 协作线程池。

验收：正常响应、无响应、忽略 SIGTERM、取消、提前退出和后代持有 stdout 的假进程都在明确预算内结束，并允许下一次刷新。

### F03 · P1 · 热缓存会漏掉恢复使用的旧会话

位置：`Sources/CodexBarCore/Vendored/CodexTokenScanner/CodexTokenScanner.swift:2414`、`:2430`、`:2445`。

按最近修改时间回查旧日期目录只在缓存为空或根目录变化时运行。缓存存在后，一个创建于扫描窗口外、且不在有效缓存候选里的旧会话即使今天追加 Token，也可能完全不进入扫描列表。

离线复现：首次统计 100；给旧会话追加当天 50 后，普通刷新仍为 100；强制重扫得到 150。影响账户缺今日桶时的本机补今日，也影响本机 30 日回退。

修复：把“候选文件发现”和“文件增量解析”分开；让近期修改的旧会话能够持续被发现，可采用有周期的目录校准或文件变更索引。不要简单改成每五分钟全量解析所有历史文件。

验收：同一合成历史在冷启动、热缓存、恢复旧会话和强制重扫下，产生相同日汇总。

### F04 · P2 · Kimi 缺少用量字段被解释为剩余 100%

位置：`Sources/CodexBarCore/KimiCodeUsageService.swift:134`。

`used`、`remaining` 都不可用时默认已用为 0。离线输入 `{"usage":{"limit":100}}` 成功解析为每周剩余 100%。

修复：至少有一个有效用量字段才建立可信窗口；缺失/错类型应返回未知或无效响应，由上层保留历史可信值。未知不能转换为满额。

### F05 · P2 · 任意额度窗口被兜底标成五小时

位置：`Sources/CodexBarCore/KimiCodeUsageService.swift:109`。

找不到 300 分钟窗口时取 `limits.first`，但固定传入 300 分钟。离线输入唯一的 60 分钟窗口，结果仍为 fiveHour、windowMinutes=300。

修复：只接受明确识别的五小时窗口，找不到则为空。确有历史协议需要兼容时，用具体协议版本/结构约束兼容。

### F06 · P2 · 合法 JSON 空白会导致 Token 事件被跳过

位置：`Sources/CodexBarCore/Vendored/CodexTokenScanner/CodexTokenScanner.swift:2069`。

入口预筛只识别紧凑的 `"type":"event_msg"`。带空格的 `"type": "event_msg"` 会在到达通用 JSON 回退前被丢弃。

离线复现：语义相同的 token_count 行，紧凑版本得到 100，带合法空白的版本为空。

修复：让候选筛选不依赖 JSON 的格式空白；保留快速解析，但未知布局进入通用解析。增加空白、字段顺序、转义和长行的等价样例。

### F07 · P2 · 本地 Token 缓存没有绑定时区/日历

位置：`Sources/CodexBarCore/Vendored/CodexTokenScanner/CodexTokenCache.swift:55`；`CodexTokenScanner+Timestamp.swift:105`；`CodexTokenScanner.swift:2370`。

事件按 `Calendar.current` 归入自然日，但缓存没有记录时区或日历，刷新条件也不因它们变化而失效。

离线复现：上海时区的 1 月 2 日 100 Token，切换洛杉矶后普通刷新仍记在 1 月 2 日；强制重扫正确归到 1 月 1 日。复现仅改变测试进程环境。

修复：缓存身份包含日历/时区规则，并通过统一时间上下文传递给账户聚合与本地扫描；上下文变化时重建日桶。

### F08 · P2 · Kimi 会员读取可能把聊天示例当成真实额度

位置：`Sources/CodexBarCore/KimiMembershipService.swift:94`、`:104`。

找不到验证过的会员页时回退扫描整应用，只要含“总使用量 xx%”就生成会员值。离线传入 `你可以这样写示例：总使用量 97.41%`，得到 usedPercent=97.41 的会员对象。现有防误识别测试没有包含这种真正冲突的聊天文本。

修复：限定在确认过的会员页面或可信语义容器内；移除整应用文本兜底。无法确认来源时保留带陈旧状态的旧数据或显示不可用。AX 结果还应记录与 API 不同的数据来源。

### F09 · P2 · 界面不能可靠表达陈旧数据与估算来源

位置：`Sources/CodexBarWidget/CodexBarWidgetViews.swift:130`；`Sources/CodexBarCore/CodexSnapshot.swift:182`；`Sources/CodexBar/CodexBarApp.swift:96`。

- Kimi 主额度优先显示会员，但更新时间对 Code 和会员取最大值。会员凭据不可用、保留旧会员而 Code 刚更新时，旧月度额度上方出现刚更新的时间。
- 更新时间仅显示 HH:mm，前一天缓存与今天数据无法区分；Widget 没有按数据年龄变化的失效状态。
- 菜单在有快照时优先显示数据，刷新错误被旧快照分支遮蔽。
- `tokens.source` 虽然存在，Widget 与菜单的 Token 显示没有使用它；本机估算、账户加本机今日和纯账户值在用户眼里没有区别。

修复：每个来源展示自己的成功时间、可信来源及 fresh/stale/unavailable 状态；跨天显示日期；设置合理陈旧阈值，重置时间已到不能直接当作额度恢复。保留现有中号布局，通过简短状态文案/菜单补足信息。

### F10 · P2 · 快照“写成功”不能证明 Widget 能读到，新旧选择也不完整

位置：`Sources/CodexBarCore/CodexSnapshotStore.swift:38`、`:58`、`:90`、`:108`。

主程序写 Application Support 和手工拼接的 Widget 私有容器路径，只要任何一个成功就返回 true，写失败被静默吞掉。扩展只能从自己的应用支持目录读取。因此主程序本地写成功、Widget 那份失败时仍报告成功并请求刷新。

另一个离线复现：两个快照的 Codex updatedAt 相同，Kimi 时间分别为 200 和 300；`loadNewest([old,new])` 仍选择 Kimi=200。Kimi 独立更新不会推进顶层 Codex 时间，副本分歧时可能读回较旧 Kimi。

修复：返回每个目标的写入结果和可脱敏错误；区分本机保存与 Widget 发布成功。长期应验证使用现有 App Group 的标准共享容器作为权威存储，并设计兼容迁移；快照单独拥有 schemaVersion、revision/generatedAt，各来源另有 observedAt。迁移前保持现有 bundle、group、widget kind 不变，并以新包的扩展读取验收。

### F11 · P2 · 旧快照迁移会伪造来源和累计口径

位置：`Sources/CodexBarCore/CodexSnapshotStore.swift:169`、`:201`、`:209`。

找不到 codex entry 时直接取 entries.first；来源硬编码为账户；缺 lifetime 时把已有 dailyUsage 相加当 lifetime，但没有证明 dailyUsage 覆盖全部历史。

离线复现：仅含 other-provider、一个 70 Token 日桶且没有 lifetime 的旧 JSON，被转换为 Codex 账户来源、累计 70。现有迁移测试还明确期待把日桶和当累计，固化了这个错误口径。

修复：仅迁移明确属于 Codex 的记录；来源未知保持未知；累计字段缺失则为空，不能由有限日桶伪造。迁移逻辑独立并有 schema 版本。

### F12 · P2 · 畸形 Codex 额度响应被吞成成功空快照

位置：`Sources/CodexBarCore/CodexUsageService.swift:209`、`:34`。

每个窗口的解码使用 try?，无法区分字段合法缺失和存在但损坏。离线响应 `{"rateLimits":{"primary":{"usedPercent":"broken"}}}` 仍让 fetch 成功，额度为空且更新时间变新；上层会替换掉原本有效的 Codex 额度。

修复：明确区分 missing、unsupported、invalid；有效的缺失窗口可以兼容，存在却损坏的窗口必须暴露质量状态，并避免覆盖最近可信值。Token 账户解析失败、本机扫描失败也应有诊断而非仅 try?。

### F13 · P2 · 凭据变更期间的旧刷新可能重新写回旧结果

位置：`Sources/CodexBar/CodexBarApp.swift:245`、`:352`、`:374`。

刷新中收到新的刷新请求会直接 return。此时移除 API Key 会清空并保存 Kimi，随后要求刷新却被挡住；先前已发出的请求成功返回后，仍可把旧 Kimi 值重新写入。更新 Key 也没有防止旧请求覆盖当前状态。

修复：刷新请求支持合并待执行标志；凭据变化推进 generation，并取消旧任务或拒绝其结果提交。保存结果前核对请求所属 generation。不要用一个布尔锁承担所有生命周期管理。

## 工程与维护债务

### F14 · P2 · 重构前缺少 Git 提交基线

当前 `git rev-parse --verify HEAD` 失败，源码、测试和配置均未跟踪。本次不自动提交，但正式优化前应先核对忽略规则和待提交内容，建立源码基线，再按修复主题分批提交。否则难以证明“只修改了哪些逻辑”、回滚或做回归比较。

### F15 · P2 · 签名要求与项目说明不一致

`Scripts/package_app.sh:20` 默认指定本机的 CodexBar Local Signing，`:121` 要求证书列表中有该名称，`:133` 执行签名。AGENTS 却把 make package 描述成 ad-hoc；README 未列证书前置条件。干净机器会构建到后期才失败，设置签名身份为 `-` 也过不了当前存在性检查。

建议先明确当前 macOS Widget 所需的签名方式，把检查前置并写清文档；不签名编译与本机签名安装分开。不能未经实机验证直接更换签名策略。本轮没有执行相关钥匙串/签名步骤。

### F16 · P3 · 多份构建配置和验证入口有漂移

`Makefile:15` 的 build 用 SwiftPM Widget target；实际包用 `Scripts/package_app.sh:42` 的 Xcode 工程。`Scripts/lint.sh:49` 靠源码关键字判断打包契约。正常 build/test/check 没有包含 Xcode 扩展编译，本次额外补跑才覆盖到该边界。

`WidgetExtension/project.yml:22` 显示名为 CodexBar，而实际 Info.plist 是 Codex 额度；重新生成工程可能覆盖中文名称。

建议统一配置权威来源，新增可复用的无签名扩展验证入口，并建立 macOS 持续集成。版本、标识、源码成员和生成文件一致性应有自动校验。

## 哪些代码值得拆，哪些应该保留

| 模块 | 当前规模/问题 | 建议边界 |
| --- | --- | --- |
| CodexBarApp.swift | 451 行；菜单、刷新编排、合并、持久化、凭据操作、登录启动、Widget 重载集中 | AppDelegate 保留生命周期；RefreshCoordinator 管请求和结果；菜单控制器管展示；持久化独立 |
| CodexTokenScanner.swift | 2,547 行；Vendored 总计 4,496 行，约占活动源码 58%；文件发现、父会话定位、继承差值、快/慢解析、缓存状态交织 | 先修复并锁定行为，再提取 FileDiscovery、SessionResolver、EventDecoder、TokenAccumulator、CacheStore；保持增量、fork、subagent 去重 |
| KimiMembershipService.swift | 392 行；凭据、JWT、AX、文本、HTTP、回退策略混合 | CredentialStore、MembershipClient、AXReader、来源选择策略各自独立；平台访问与纯数据逻辑分离 |
| CodexSnapshotStore.swift | 264 行；路径、双写、新旧判定、迁移并存 | 存储位置策略、读写发布结果、schema 迁移分别测试 |
| CodexSnapshot / UsageService | Codex 专属模型作为多来源总快照；单一更新时间与多个来源不匹配 | 内部建立各来源独立状态与中性总快照；外部 JSON 契约做版本兼容迁移 |
| HTTP/日期解析辅助 | 少量重复且错误映射不统一 | 小型可注入 transport、时钟和日期处理即可，避免泛化框架 |
| Widget 视图 | 已有小视图拆分，314 行 | 保留布局结构，补状态展示模型与时钟注入，不需要为拆而拆 |
| TokenScanExecutor | 已隔离扫描线程并处理取消状态 | 保留；补排队取消/运行取消验证，复用其可测试思路 |

长代码并非都应删除。扫描器的累计差分、fork/subagent 去重、截短文件恢复、末行完整性和 parser hash 都是有价值的复杂性。应移除的是隐式状态和未经约束的兜底，不是这些统计保障。

扫描器还有两项明确的性能设计债务，尚未测量真实会话库上的耗时：

- `CodexTokenScanner.swift:2513` 保留历史最早扫描范围，缓存缺少与产品窗口对应的保留策略，而缓存文件每次整体编码写盘。应将长期需要的会话身份/父基线索引与有限窗口日桶分开管理，避免直接清理掉去重依据。
- `CodexTokenScanner+Cache.swift:571` 将结束日期向前推进也视为窗口扩大，再由 `CodexTokenScanner.swift:2541` 触发完整扫描。跨天因此会让所选文件失去增量优势。应区分“向过去扩展需要补历史”和“向未来推进只需追加”。优化前后用同一合成语料验证结果相等，并测冷启动、热刷新、跨天的耗时与读写字节量。

## 系统完善顺序与验收

1. **建立可回滚基线，补失败场景测试。** 将本次复现转成项目回归用例；优先增加刷新协调器和进程生命周期测试，避免只测 parser 的正常响应。
2. **先修运行与数据正确性。** 完成 F01–F08、F11–F13；每一项修复独立验证，再跑 make test/check。缓存优化必须比较冷缓存、热缓存和强制重扫的结果。
3. **统一可信状态和发布状态。** 各来源保存 value、source、lastSuccessAt、lastAttemptAt、status、errorCode；未知与 0 分开；过期与已刷新分开；本机保存与 Widget 可读分开。先完成内部模型，再迁移持久化契约。
4. **改善后台刷新。** 正常维持五分钟；临时网络失败有有限退避，凭据无效停止无意义重试；唤醒和手动刷新优先；每个来源有总时限；慢本机扫描不能阻塞已经拿到的额度发布。性能目标以合成规模测量和实际刷新日志确定，本次没有做真实会话库性能基准。
5. **按表中职责逐步拆分。** 一次只迁移一个边界，不改变统计口径。把每次提交与对应行为回归关联，避免批量改名和大范围格式改动混入。
6. **补交付链路与诊断。** make test/check、真实 Xcode 无签名编译和配置一致性纳入固定检查；诊断只记录来源状态、耗时、错误分类和写入目标结果，不记录凭据/聊天正文。签名安装后的最终验收要核对新 bundle、版本、扩展注册，以及桌面组件实际读到新快照。

值得新增的测试矩阵：首次无 Codex但 Kimi成功；单来源失败保旧；凭据变更遇到在途请求；过期会员+新 Code；本机/账户来源切换；Widget 写失败而本机写成功；同 Codex 时间下 Kimi 更新；迁移非 Codex/不完整历史；旧会话恢复；JSON 空白等价；时区变化；取消/超时/忽略 SIGTERM；真实扩展无签名构建。

现有唯一布局测试只在 342pt 宽度下检查 fitting height ≤164pt，不能证明文字不截断、来源匹配或新包桌面效果。保留这项有用的高度检查，再补固定时钟下的少量状态测试与最终原生界面验收。

## 尚未验证的硬化项

- Kimi AX 遍历限制节点数，但没有总耗时限制或取消点；目标应用卡顿时的实际影响还需隔离测量。
- API Key 原子写后再设置 0600，目录未显式设 0700；可以优化为创建即限制权限并测试失败清理。本次没有证据表明真实凭据已经泄露。
- 数值解析中部分 `Int(Double)`、累加和单位换算未检查溢出/非有限值；应针对异常数据加边界保障，本次未模拟主应用崩溃。
- 真实账户接口兼容性、当前安装包的运行状态、WidgetKit 调度和最终签名注册未在本轮验证。它们需要后续明确的真实运行验收，不能由本次编译通过替代。

## 离线证据索引

- 本次核心快照/畸形响应探针：`/var/folders/t6/qcfgsx3n77v1bcf7p_r4tjv80000gn/T/codexbar-audit-core-ww1tz9a4/Probe.swift`、`results.txt`。链接本次 make test 生成的 Core 对象文件，无真实 provider 请求。
- 假进程探针：`/var/folders/t6/qcfgsx3n77v1bcf7p_r4tjv80000gn/T/codex-provider-audit-hslj3x1y/Harness.swift`、`mock-codex`。
- Kimi parser/聊天误识别探针：`/var/folders/t6/qcfgsx3n77v1bcf7p_r4tjv80000gn/T/codex-parser-audit-ejzox1bz/Harness.swift`。
- 扫描器探针：`/tmp/codex-scanner-audit/main.swift`、`results.txt`。使用原扫描器源文件及日志/hash stub；会话均为合成数据，不修改系统时区。
- 以上临时路径可能被系统清理；确定结果与触发输入已记录在各发现中。正式修复时应将必要样例纳入长期测试。
