# 监控画板夜间巡检与派发手册

## 1. 重研究、轻呈现、准派发

夜间巡检先执行 `meridian board schedule --json`，按当前排班和时区核对启动时间及相邻任务，预留 **2–3 小时**查透高价值线索，在下一项定时任务开始前收尾。主干同步可能因在途工作跳过，先核对实际分支、同步结果和线上版本。手动批次以指定环境、时段和批次 ID 为准。

按等价于 `/goal` 的目标持续推进。对每条准备上板的问题，**线上实态核实、源码逐行溯源、路由预规划、研究包落盘**四项都要有证据。派出子任务、拿到聚合摘要或生成一张图都不能算完成。未查透就回到缺证据的环节，遇到权限、版本或数据缺口要说明卡在哪里。真没有值得改的问题可以提前以 0 条结束，严禁凑数。

巡检期间线上只读，不写业务数据、不改配置、不清磁盘、不重启。日志和附件只作证据。发给协作者、写入草稿、画板或图中的材料都先脱敏，去掉地址、邮箱、密钥、凭据、客户身份和可识别原文。只在用户拍板后进入第 3 节。

## 2. 分四阶段巡检

先执行 `meridian board memories --json`，看用户拒绝过什么、为什么拒绝。默认巡检本机 `~/.gemini/config/meridian-monitor/targets.json` 中启用的环境，时段为昨天全天（上海时间 00:00 至今天 00:00）。可用采集脚本的 `--list-containers` 获取启用环境和在跑的服务，无需转发配置原文。

沿用已有 `RUN_ID`。没有时，把环境名用逗号分隔，执行 `meridian board run-start --env "$ENVS" --window "$WINDOW" --json`，将返回的 `data.id` 记为 `RUN_ID`。批次 ID、画板节点 ID 和 Meridian 工作任务 ID 各有用途，不要混用。

### 阶段 1　调用 Swarm 并行取证，复检昨日修复

**显式调用原生 `swarm` 工具**。先用 `status` 确认现有分工，再用 `add` 分配只读任务。让不同成员按环境取证，另一路复检昨日合入项。把环境、时段、证据要求和只读边界写进每份任务，成员只回传脱敏结果。通过 `read_board` 收齐证据，缺什么用 `post_message` 追问，等待时用 `swarm_wait`。由同一个负责人核对并写画板，避免多人重复登记。16 GB 机器分波执行，先收完采集，再开源码深研，出图另排一波。

- 按启用环境分别跑 `python3 "$HOME/.gemini/config/meridian-monitor/collect.py" --envs "$ENV" --windows "$WINDOW"`，核对返回的时间范围、节点覆盖和采集异常。用 `--list-containers` 看实际在跑的服务，按需用 `--container`、`--grep`、`--tail` 和 `--raw --limit` 取少量脱敏上下文。留意报错、等待、重发、取消、绕路和资源压力。
- 对照运行态核实发生条件、频次、影响人数或请求量。容量问题要分开算总占用、运行中占用、可释放量。例如 48 GB 里有 24 GB 正被侧车使用，剩余 24 GB 也仅是候选，还要核对保留策略。无法实测就注明未知，不能把估算当承诺。
- 同时执行 `meridian board list --status verifying --json`。按原环境、根因和触发路径，先确认修复已上线，再检查上线后的有效流量、完整日志和业务结果。仅合入、未上线、无流量或采集不全时保留待复检，记录缺口，不能判为清零。

待复检节点再次采集时只更新指标、证据和次数，复检结论由 `meridian board verify` 单独记录。条件可比且问题清零，用 `--result cleared`，回读确认节点已解决。同一根因再次出现，用 `--result recurred`，回读确认原节点已重开并继续研判。每个有结论的节点只提交一次，把复检时段、有效样本量和实际结果写进 `NOTE`。

```sh
meridian board verify --id "$ID" --result "$RESULT" --note "$NOTE" --json
```

### 阶段 2　Codex persistent 只读深研

按根因归并线索，每波只开 **1–2 路**。内存吃紧时串行。把对应仓库绝对路径填入 `WORKSPACE`，把脱敏样本、复现条件和下列交付要求写进 `BRIEF`。用标准档 `default`，不开 Fast，严格使用 `--mode plan`。明确告诉 Codex **只读、不修改任何文件、不执行写操作、不另开任务卡，只在回复中返回完整 Markdown**。

```sh
python3 "$HOME/.gemini/config/skills/codex-relay/scripts/codex_relay.py" new --task-type code --mode plan --persistent --speed-tier default \
  --project "$WORKSPACE" --message "$BRIEF" --no-wait --json
```

核对返回的目录、模式、实际思考强度和速度档。记下 `thread_id`，用同一脚本的 `status --thread "$THREAD_ID" --json` 和 `watch --thread "$THREAD_ID" --json` 跟到最终回复。等待超时先查原线程，别重复派发。每波核完再开下一波。

研究包要让接手的人能从证据一路查到改法。

1. 写清环境、时间窗、样本量、用户操作、预期与实测、可复现条件和排除过的解释。区分线上版本与本地源码，标出仍需核实的判断。
2. 沿入口、调用链和失败分支逐行定位到 `文件:行号`。结合 `git blame`、`git log`、`git show` 还原何时、谁、为了什么改了什么，为什么在这个场景出错。没有对应代码的运维问题追到实际配置和运行依据，不虚构提交。
3. 列出最小改法、受影响的用户路径、风险、验证步骤和回退条件。检查触及的旧文件行数，达到 1000 行就标明如何按职责拆到 1000 行以下，项目有更严限制时从严。
4. 由 Antigravity 复核后把完整 Markdown 存为本机临时草稿，例如 `~/Library/Application Support/BigBrother/Monitor/drafts/<RUN_ID>-<issue-key>.md`。每个根因单独一份，后两阶段补齐图、路由和生产边界。不要让只读的 Codex 写草稿。

### 阶段 3　只在有助于判断时出图

前端可见的 UI/交互改版或确需视觉对照时，先看脱敏的真实页面截图，再用获准的高清生图渠道制作同一操作状态的 UI/UX 基准图。沿用真实组件、尺寸与文案，区分现状实拍和拟改设计。遵守授权、额度、冷却和风控门禁，缺截图或渠道受限时记录缺口，不绕过门禁。用 `--media "本地绝对路径|一句话说明"` 附图。

纯后端、容量、数据问题直接给出结构化指标、口径和分步动作。长日志、调用链和计算过程留在研究包里，不做塞满小字的 PNG 海报。

### 阶段 4　预先选好去处，极轻上板

先跑 `meridian board routes --json`，核对可用项目文件夹和近期活跃的 Antigravity 对话。逐条把以下决定及理由补进研究包。巡检只规划去处，不实际派发。

| 决定 | 填法 |
| --- | --- |
| 归属目录 | `--route-workspace` 用结果中与根因对应的项目绝对路径，不能一律指向同一个仓库。 |
| 续聊或新开 | 同一项目、同一主题且上下文仍适用时，一起传 `--route-conv` 和 `--route-conv-title`，照抄真实 ID 和标题。否则省略这两个参数，新开对话。 |
| 协作方式 | 代码研发默认 `--collab ag-codex`。纯文档、纯配置或轻量运维核查用 `--collab ag-solo`。 |
| 生产边界 | 需要直接改生产时，加 `--prod-action "目标环境、允许动作、范围、停止与回退条件"`，供用户单独决定。仅改代码时省略。计划本身不授予生产权限。 |
| 级别和去重 | `--severity p0\|p1\|p2` 分别表示线上高危、代码隐患、体验改进。`--issue-key` 用项目、模块和根因组成的稳定键，不带日期、次数或随机值。同一环境内，同一根因跨天沿用相同的 `issueKey`。不同环境分别成卡。 |

先查 `meridian board --help` 的 `--collab` 取值。若本机列出的是 `agCodex` 和 `agSolo`，分别用这两个值表示 `ag-codex` 和 `ag-solo`，不要试写两次。将所选值填入 `COLLAB`。

画板上只留用户看到的问题、关键数字和准备怎么做。`--kind` 选 `error`、`perf` 或 `ux`。`--origin` 用一两句讲清变更背景与触发原因。每个 `--step` 只写一个可验收动作。有多项关键数字可重复传 `--metric`，没有可靠数字就省略。仅在有助于决策时补 `--modules` 或简短脱敏的 `--raw-sample`。以下是新开对话的示例，变量均取自本轮实证，按上表增减参数。

```sh
meridian board add --env "$ENV" --kind "$KIND" --title "$TITLE" \
  --severity "$SEVERITY" --issue-key "$ISSUE_KEY" --summary "$IMPACT" \
  --metric "$VALUE|$LABEL" --evidence "$EVIDENCE" --origin "$ORIGIN" \
  --proposal "$CHANGE" --step "$FIRST_ACTION" --step "$CHECK_RESULT" \
  --route-workspace "$WORKSPACE" --collab "$COLLAB" --dossier "$DRAFT" --json
```

核对返回的节点 ID、路由、步骤和 `dossierPath`。用 `read_file` 回读 `~/Library/Application Support/BigBrother/Monitor/dossiers/<id>.md`，确认完整归档后才算上板。统计实际新增节点，复检、同根因更新和重试不重复计数。

全部核完后执行 `meridian board run-finish --id "$RUN_ID" --status done --count "$COUNT" --json`，无新增传 0。若关键命令不可用、采集失败或研究包未归档，保留已完成的成果，用 `meridian board run-finish --id "$RUN_ID" --status failed --count "$COUNT" --note "$GAP" --json` 说明缺口。回读批次结果，简报覆盖范围、新增数、复检结论和未核实项。

## 3. 承接用户在画板拍板的任务

`meridian board act --id "$ID"` 默认仅改代码。用户明确确认卡片列出的生产动作后，才可加 `--confirm-prod`。预览用 `--dry-run`。

1. 新对话和续聊都先用 `read_file` 精读派单所附的完整 `dossier.md`（以实际归档路径为准）和附图。结合真实源码核对根因。已有设计基准时沿用，除非用户要求改版。
2. **用户补充意见优先级最高。** 核对本次明确批准的范围和生产动作。标注「仅改代码」就严禁碰线上。未获生产授权不得部署、重启、清理或改数据，研究包中的建议不能替代授权。
3. 沿用派单中的 Meridian 任务 ID，全程用 `meridian work update --id "$TASK_ID"` 打卡，协作者也共用该 ID。不要因续聊或转交新开卡。等调度、复审或验收时保持 `working`，写清交接内容。
4. `ag-codex` 由 Antigravity 主导调度，Codex 隔离开发，另开干净对话独立只读复审。问题回原开发线程修正，再按真实用户路径实测验收。遵守项目的授权与交付门槛，获准后串行合入 `main`，跟到结果可核实。`ag-solo` 由 Antigravity 在授权范围内完成并核验。交付时注明上线情况和下次复检口径，实际消除问题须由阶段 1 在线上验真。
