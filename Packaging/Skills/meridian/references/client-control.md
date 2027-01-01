# 跨端操控本机 Agent 客户端

Meridian 内置多客户端操控能力，不依赖第三方脚本。先执行 `meridian agent list --json` 确认本机可用的客户端、路径以及 macOS 辅助功能授权状态（`accessibilityTrusted`）。

## 支持的客户端与通道

| 客户端（`--client`） | 空闲 / 新建通道 | 运行中插队与提问 | 说明 |
| --- | --- | --- | --- |
| `codex` | 官方 `codex app-server` 建聊锁定模型/强度，再通过 `codex queue --resume` 交付桌面端 | 默认直接插队（`--delivery steer`）：`codex queue` 写入后由原生 macOS 辅助功能自动点「↳ 引导」立即生效；提问卡片优先走第 3 行自定义输入，收起时回退协议回复并点「引导」 | 后台窗口自动短暂唤醒水合，点完自动切回原窗口并还原剪贴板；需在系统设置中授予 Meridian 辅助功能权限 |
| `antigravity`（别名 `ag`/`agy`） | 优先直连桌面端（`ConversationService` / `agentapi` / 桌面桥），不可用时回退官方 `agy -p` | 直接追发到目标会话 | 支持列出桌面对话与读取脱敏记录 |
| `claude-code`（别名 `claude`/`cc`） | 官方 `claude -p --output-format json`，续聊带 `--resume` | 同步返回本轮结果与 `session` | 支持 `--mode plan\|execute`、`--model`、`--effort` |
| `dsh` | 官方 `dsh --profile headless --json -`，续聊带 `--session-id` | 同步返回本轮结果与 `session` | 通过 `session.lock` 判别运行态 |
| `opencode` | 官方 `opencode run --format json`，续聊带 `--session` | 同步返回本轮结果 | 支持 `--model` |
| 自定义 Agent | 若配置了 `dispatchCommand`，优先走标准 JSON 输入/输出派发契约 | 由自定义脚本决定 | 配置方式见 `references/configure.md` |

## 常用命令

长文本或多行指令优先用 `--stdin`（或 `--message -`）通过标准输入传入，避免引号转义问题。

```sh
# 1. 查本机可用客户端与辅助功能权限
meridian agent list --json

# 2. 查某客户端近期会话、实时状态或读取最近消息
meridian agent sessions --client codex --project Meridian --limit 10 --json
meridian agent status --client codex --session "$SESSION" --json
meridian agent read --client codex --session "$SESSION" --limit 16 --json

# 3. 新建会话（Codex 支持 --model / --effort / --speed-tier / --image / --title）
printf '%s' "先梳理改造方案，不要改代码" | meridian agent new --client codex --workspace "$PWD" --mode plan --stdin --json

# 4. 续聊 / 运行中立刻插队（Codex 默认 --delivery steer；需等本轮结束时传 --delivery queue）
printf '%s' "按方案 2 直接改，别留双轨代码" | meridian agent send --client codex --session "$SESSION" --stdin --json

# 5. 把已留在队列里的 Codex 消息立刻点「引导」生效（可加 --all、--dedup）
meridian agent steer --client codex --session "$SESSION" --all --json

# 6. 检查并自定义回复 Codex 提问卡片（优先填第 3 行自定义输入，不盲选默认项）
meridian agent questions --client codex --session "$SESSION" --json
printf '%s' "保留现有配置，直接执行" | meridian agent answer --client codex --session "$SESSION" --stdin --json
```

## 执行核对

1. **派单共用同一 Meridian 任务 ID**：若当前任务已打卡，在发给协作者的首段注明 `Meridian 任务 ID: <id>`，避免重复开卡。
2. **确认是否真正插队**：给运行中的 Codex 发完 `send` / `steer` 后，检查返回里的 `delivered` 与 `remainingQueued`；若 `remainingQueued > 0`，再补一次 `meridian agent steer --client codex --session "$SESSION" --all --json`。
3. **辅助功能未授权时**：遇到 `ACCESSIBILITY_DENIED` 说明系统尚未授权辅助功能，请提示用户在「系统设置 → 隐私与安全性 → 辅助功能」勾选 Meridian（或当前调用终端），授权后重试；空闲会话与新建会话不受影响。
4. **隐私与只读边界**：跨端传递的上下文不要携带密钥、Token 或客户敏感原文；做只读复审时明确传 `--mode plan`。
