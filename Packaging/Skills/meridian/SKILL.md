---
name: meridian
description: 用同一任务 ID 汇报进展、交接和验收，按本机设置选择 Agent、基座和协作流程。也可查询用量、内存、账号和监控看板。
---

接到开发、调研、设计、文档或运维任务时，在下列节点打卡。纯问答、只读复审或禁用工具时跳过。每次用一句话写清实际进展，不贴日志、隐私或密钥。
用 `meridian config show --for "$CLIENT" --json` 查自己的角色、工作区和流程。`CLIENT` 是已注册的 Agent 编号。未知时用 `meridian config show --section agents --json` 核对。
按 `workflow.stages` 选择当前环节的 `id` 填入 `STAGE`。有外轨时，日常事务可用 `workflow.outside.id`。收到协作流程时按步骤交接，遵守新会话、复审和返工约定。
已有任务 ID 就一直用 `--id ID` 续写。转交时传递同一个 ID，换端或换对话时带上自己的会话 ID 和准确的侧栏标题。未知信息省略，别猜。

1. 先接单的一端开单，把 `data.id` 传给协作者。标题用 8–22 字写清交付物。在 Git 仓库内可省略项目名。
   `meridian work update --project "$PROJECT" --title "核对清单导出字段" --client "$CLIENT" --conversation "$SESSION" --stage "$STAGE" --note "正在核对门店编号。" --json`
2. 换环节或接力时续写。返工加 `--rework`，验收图或 GIF 用 `--media "路径|说明"`，可传多张。
   `meridian work update --id ID --client "$CLIENT" --conversation "$SESSION" --conversation-title "$TITLE" --stage "$STAGE" --state working --note "$NOTE"`
3. 只有等用户本人决定、看效果或授权时，才用 `meridian work update --id ID --state needs_you --ask "门店编号要保留开头的零吗？"`
   等调度、独立复审或其他 Agent 确认时保持 `--state working`，写清待交接内容。缺外部条件用 `--state blocked`，暂放用 `--state paused`。
4. 验完收工。切新单或合车前先收掉旧单。交付环节由当前流程决定。
   `meridian work done --id ID --note "导出的编号和原表一致。" --deliverable "清单导出入口"`

## 按需查询

任务用 `meridian work list --json`，播报用 `meridian work feed --hours 3`，周报用 `meridian digest week`，打开流水线用 `meridian open pipeline`。
配置、迁移、增减 Agent 或同步 Skill 前读 `references/configure.md`。诊断用 `meridian config doctor --json`。
巡检、上板或处理看板派单前读 `references/monitor-board.md`。打开看板用 `meridian open board`。
用量用 `meridian token summary --range today --json`，内存用 `meridian memory --top 10 --json`。
账号用 `meridian accounts list --json`，切换策略用 `meridian accounts policy --json`。遇到额度或切换问题先读 `references/account-switching.md`，运行中的 Codex 只查不切。
跨端操控 Codex、Antigravity、Claude Code、DSH、OpenCode 等客户端（新建、续聊、运行中插队、读记录与回提问）前读 `references/client-control.md`。
找不到命令时试 `~/.local/bin/meridian --version`。
