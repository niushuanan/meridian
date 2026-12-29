---
name: meridian
description: Antigravity 和 Codex 用同一任务 ID 主动汇报进展、贴验收图，也可查用量、内存、账号额度与切号策略。
---

接到开发、调研、设计、文档或运维任务时，在下面四个节点打卡。纯问答、只读复审或禁用工具时跳过。只写一句真实进展，别贴日志、隐私或密钥。
先接单的一端开单，把返回的 `data.id` 随任务传给另一端。**已有 ID 就全程用 `--id ID` 续写，不再开卡。** 同一对话切新单或合车时，先用 `work done` 收掉旧单，合车只保留一个 ID。
开工、换端或换对话时带上自己的 `--client`、`--conversation` 和侧栏原题 `--conversation-title`。Codex 用 `$CODEX_THREAD_ID`，Antigravity 用当前会话 ID。未知信息省略，别猜。

1. 开工。`--project` 填产品或项目名。在 Git 仓库或 worktree 里可省略，CLI 会归到主仓名下。标题用 8–22 字说清交付物，去掉派单前缀、分支名和 MR 号。
   `meridian work update --project 项目 --title "优化交班清单导出" --client codex --conversation "$CODEX_THREAD_ID" --stage code --note "我先核对门店要导出哪些字段。" --json`
2. 换阶段或接力。按实际进展换环节，返工加 `--rework`。
   `meridian work update --id ID --client antigravity --conversation 会话ID --conversation-title "核对交班清单" --state working --stage check --note "导出已经接好，正在核对门店编号。"`
3. 等用户本人拍板。**先判断你在等谁**：只有确实需要人类用户亲自决定、看效果或给授权时，才用 `--state needs_you --ask "..."`（或 `--stage ok`）；若是等 Antigravity 调度方、独立复审、审片官或其他 AI 接力确认，保持 `--state working` 留在当前真实环节，把待交接内容写在 `--note` 里。若当前对话由用户本人直接交互且确实要他拍板，不论哪一端都正常用 `needs_you`；主控端接手处理或自己能拍板时保持或切回 `--state working`。卡住用 `--state blocked --note "还缺一份交班样表。"`，暂放用 `--state paused`。
   `meridian work update --id ID --state needs_you --ask "门店编号要保留前面的零吗？"`
4. 验完收工。
   `meridian work done --id ID --note "导出的编号和原表一致了。" --deliverable "交班清单导出入口"`

调研、方案、UI 设计和写代码用 `--stage code`。自检复审用 `check`，部署上线用 `deploy`，实测验收用 `verify`，确认拍板用 `ok`（仅等用户本人），送审预检用 `tokyo`，合入交付用 `ci`。汇报和日常事务用 `other`。
录了验收 GIF 或截了关键图，打卡时顺手带上 `--media "路径|一句话说明"`，主人在 Meridian 里点开就能看～`update` 和 `done` 都能贴多张。
`meridian work update --id ID --stage verify --media "验收.gif|完整流程" --media "详情.png|关键画面"`

## 按需查询

- 任务用 `meridian work list --json`，播报用 `meridian work feed --hours 3`，周进展用 `meridian work stats --days 7` 或 `meridian digest week`，看板用 `meridian open pipeline`。
- 监控画板写入用 `meridian board add --title "..." --env "线上主站" --kind frontend|backend --media "图|说明" --json`，查避坑记忆用 `meridian board memories --json`，完结采集用 `meridian board run-finish --id ID --count N`，打开画板用 `meridian open board`。
- 用量用 `meridian token summary --range today --json`，内存用 `meridian memory --top 10 --json`。
- 账号与策略用 `meridian accounts current --json` 和 `meridian accounts policy --json`。查额度用 `meridian accounts check-limit --thread 线程ID --json`，预演用 `meridian accounts auto-switch --thread 线程ID --dry-run --json`。
- 运行中的 Codex 只查不切，不自行重启。开启 `autoSwitchOnLimit` 后，`effectiveThreshold` 取全局和单号下限较高者，0 只看限额。正常结束触发 `thresholdReached` 只切号不续发，过载、断网或登录失败不换号。
- 仅外部 Antigravity 获授权后执行 `python3 ~/.gemini/config/skills/meridian/meridian_quota_recover.py --thread 线程ID --cwd "$PWD" --relay-script ~/.gemini/config/skills/codex-relay/scripts/codex_relay.py`。跨线程用 `--handoff-note` 交代进展和授权。
- 仅 `limitExceeded=true` 才续跑。官方号 `canResumeSameThread=true` 可接原线程，获准的 cc-switch 备用站 `requiresNewThread=true` 需新开并核对投递。`delivered=false` 先查结果，别重复发。
- 找不到命令时试 `~/.local/bin/meridian --version`。检查双端用 `meridian skill check --target all --json`。
