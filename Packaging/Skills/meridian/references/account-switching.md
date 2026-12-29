# Codex 账号切换操控手册（由 Antigravity 按 Meridian 页面策略自主执行）

账号切换没有黑盒自动脚本，全部由外部 Antigravity（AI）依据实时状态和 Meridian 账号台页面策略自主判断并调用原子命令完成。**运行中的 Codex 只查状态，绝不自行切号或重启客户端。**

## 1. 先读 Meridian 页面策略

执行 `meridian accounts policy --json`，把用户在账号台底栏配置的规则当作本次决策的唯一授权边界：

| 字段 | 含义与 AI 遵守规则 |
| --- | --- |
| `autoSwitchOnLimit` | 总开关。为 `false` 时不要自行切号，保留断点并向用户说明（除非用户本轮明确指示切换） |
| `switchThresholdPercent` | 全局切号阈值。`0` 表示仅在额度耗尽时切号；`> 0` 表示 5h 或 7d 任一未过期窗口剩余 `<=` 该值即达切换线 |
| `accountQuotaFloors` | 单账号额度下限。每个官方号的生效阈值 `effectiveThreshold = max(全局阈值, 单号下限)`，选号与留用都须高于该值 |
| `fallbackToRelay` | 官方耗尽时是否允许切到直连中转站兜底。为 `false` 时绝不切中转 |
| `preferredRelayID` | 首选直连中转站（须 `needsProxy == false`） |
| `switchMode` | 用户偏好的切换方式：`restart`（立即切换并重启）、`later`（预约退出后切换）、`confirm`（仅空闲时切，不主动重启） |

## 2. 四步决策与执行闭环

### 第一步：验明触发原因，绝不误切

运行 `meridian accounts check-limit --thread <完整线程ID> --json`，查看 `status`、`limitExceeded`、`thresholdReached`、`needsQuotaCheck`、`eventAt`：

- 只有 `limitExceeded == true`（真实额度耗尽），或任务**正常完成**（`status == "completed"`）后满足 `thresholdReached == true` 时，才进入切号判断。
- 如果是服务过载、断网、登录失败、安全拦截或手动中断（`limitExceeded == false` 且未达阈值），**绝不切号**，按普通中断处理。

### 第二步：摸清全局实时真相，先防并发重复切号

同时运行 `meridian accounts policy --json`、`meridian accounts list --json`、`meridian accounts current --json`：

1. **先看 `lastSwitch` 和当前账号（多路并发防踩踏关键）**：
   - `current` 和 `list` 会返回最近一次切换记录 `lastSwitch`（`at`、`kind`、`from`、`to`）。
   - 如果当前已经是 `mode == "official"`，且 `lastSwitch.at` 晚于本线程报错时间 `eventAt`（或本线程是旧号撞限额、当前官方号余量已充裕），说明**并发同伴刚刚已经切到了可用官方号**——**绝不要再切号**！确认 `desktopReady == true` 后，直接进入第四步原地续跑原线程。
2. **绝不凭过期缓存判“官方号全空”**：
   - 如果任意官方号缺少读数、`updatedAt` 超过 10 分钟，或刚完成一轮且 `needsQuotaCheck == true`，**先跑 `meridian accounts refresh --json`（或按单个 ID 刷新）拿到实时余量**，再决定要不要切、切给谁。
   - 若因查询冷却暂时未取到新读数，切勿直接假设该官方号已耗尽并掉进中转，应结合已知时间与状态谨慎判断或如实向用户说明。

### 第三步：选目标、看并发现场、原子执行

1. **官方号绝对优先**：
   - 在已保存官方号里，优先选择所有未过期有效窗口（5h / 7d）剩余均高于 `max(5%, effectiveThreshold)`，且最低窗口余量最高的官方号。
   - 如果本机之前临时落在中转站，而实测已有可用官方号，优先用 `--restore-official` 切回官方号。
2. **中转站仅作最后兜底**：
   - 仅在实测刷新确认**全部官方号均不可用**、`fallbackToRelay == true` 且本次确实是 `limitExceeded == true` 时，才选择 `needsProxy == false` 的首选直连中转站（优先 `preferredRelayID`，否则其他直连站）。
   - 若策略关闭或没有可用渠道，保留断点并清楚告知用户原因，不要硬切。
3. **检查并发任务再执行切换**：
   - 切号重启会短暂中断运行中的桌面任务，动前先看并发在跑对话。
   - 切到**官方号**时，Meridian 会在重启后自动向被打断的官方运行中线程续发继续指令（见返回 `resumedThreads` / `failedThreads`）；只需尽量避开隔壁正在落提交、推包或录屏的几秒关键动作即可。
   - 切到**中转站**无法续跑官方旧线程，仅在确无可用官方号时才动手。
4. **调用透明原子命令**（底层自带跨进程串行锁，并发调用不会互踩）：
   - 切官方号：`meridian accounts switch <目标ID或邮箱> --restart --json`
   - 从中转切回官方：`meridian accounts switch [目标ID] --restore-official --restart --json`
   - 切直连中转：`meridian accounts switch <中转ID或名称> --confirm-new-thread --restart --json`
   - 仅预约退出后切换用 `--later`；只预演不写入加 `--dry-run`。
   - 若返回 `alreadyActive: true`（`switched: false`），说明并发同伴刚把本机切到了同一目标，无需重试，直接进第四步。

### 第四步：切后复核与精确续跑

1. 跑 `meridian accounts current --json`，确认当前渠道与目标一致且 `desktopReady == true`；同时核对上一步返回的 `resumedThreads`，避免向已被 Meridian 自动续跑的线程重复发消息。
2. **只有 `limitExceeded == true` 才续跑失败任务**；若是在任务正常完成后触达 `thresholdReached == true`，**只切号、绝不重发已完成任务**。
3. **官方号（`canResumeSameThread == true`）**：直接在原线程续发指令从断点继续，完整保留上下文。
4. **直连中转（`requiresNewThread == true`）**：官方旧线程无法在中转续聊，必须在原项目新开衔接对话，仅交接简明进展摘要、工作区路径、已完成步骤与原有授权停止点（严禁携带凭据、token、配置文件或大段日志），发出后继续盯守直到任务收口。

## 3. 异常与安全底线

- 严禁强杀 Codex 进程，也不要绕过 `meridian accounts switch` 直接篡改 `auth.json` 或 `config.toml`。
- 遇到 `client_busy` 时，先查 `meridian accounts current --json` 确认是否同伴刚在切号，再决定重试、短等或用 `--later`。
- 遇到 `reopen_failed` 说明账号已切好但桌面端未自动拉起，不要重复切号，直接拉起桌面端或提示用户打开即可。
