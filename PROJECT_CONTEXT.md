# Meridian 8.0

Meridian 是 macOS 15 及以上的本机工作台。AI 把进展主动发给 Meridian，你可以在菜单栏看下一步该做什么，或在主窗里看接力过程、作决定、回到原会话。

开发前先读 [AGENTS.md](AGENTS.md)。每个任务使用独立 worktree，主仓保留在 `main`。日常合入只跑 `zsh -f Tests/run.zsh --fast`，不发包、不装机。

## 先把打卡接上

1. 已有可用的正式版可直接打卡。首次装机或准备升级时，按[构建和复验](#构建和复验)操作。安装器读取签名包的 `CFBundleShortVersionString`，将应用装到 `~/Applications/Meridian <VERSION>/Meridian.app`，当前为 `8.0`。原先在运行的应用会正常退出，装好后自动重开。首次安装或已退出时加 `--launch` 可直接启动。
2. `~/.local/bin/meridian` 指向正式包内的 `Contents/Helpers/meridian`，区分大小写的卷也支持 `Contents/MacOS/meridian`。安装器依次执行 `--version`、`skill install --target all --json`、`skill check --target all --json`。确认 `antigravity` 和 `codex` 均为 `true`，`duplicate` 为 `false`。重建或删除开发目录不会影响已安装的命令。
3. 两端共用[一份 Skill](Packaging/Skills/meridian/SKILL.md)（配合按需加载的[账号切换手册](Packaging/Skills/meridian/references/account-switching.md)做渐进式披露）。打包只带一份，安装时同步写入 `~/.gemini/config/skills/meridian/` 和 `~/.codex/skills/meridian/`，并自动清理旧版残留脚本。安装器不会改全局指令，可手动加入[打卡提示](Packaging/Skills/AGENTS_SNIPPET.md)。
4. 打开 `meridian open pipeline`。第一次打开[空白时间线](dist/QA/v8-empty-wide.png)时，可以看到两端的安装状态。就绪代表文件安装正确，客户端需要加载并执行 Skill，任务才会出现。

## 四次打卡示例

先接单的一端开单，把返回的 `data.id` 随任务交给另一端。拿到 ID 后全程用 `--id` 续写。同一对话切新单前，先用 `work done` 收掉旧单。多单合车时收掉并入的旧单，只续写保留的 ID。示例中的项目、标题、会话和进度请换成实际值。

```zsh
meridian work update --project 门店体验 --title '整理店长交班访谈纪要' --client codex --conversation "$CODEX_THREAD_ID" --conversation-title '梳理交班最费时的环节' --stage code --step 访谈调研 --note '我来看看大家交班时最费劲的是哪一步。' --json
meridian work update --id ID --client antigravity --conversation 会话ID --conversation-title '门店交班清单' --step 归纳建议 --progress 60 --note '三位店长都提到手抄库存，我来整理改法。'
meridian work update --id ID --state needs_you --ask '先试一家店，还是三家一起试？'
meridian work done --id ID --note '试用清单验过啦。' --deliverable '访谈纪要末页附了试用清单'
```

| 用途 | 约定 |
| --- | --- |
| 开工 | 首次打卡要带 `--title` 和 `--client`。客户端可用 `antigravity`、`codex`、`claude-code` 或 `dsh`。标题用 8–22 字说清交付物，省去派单前缀和分支、MR 号。`--conversation-title` 保留客户端里的准确原题。 |
| 项目 | `--project` 填产品或项目名。在 Git 仓库或 worktree 里可省略，CLI 从 `--workspace` 或当前目录找到主仓。仓库外开单要填，显式填写的业务名始终优先。`nova-mono`、`nova-wt-fix` 和 `Nova` 统一显示为 `Nova`，`Nova 官网` 单独保留。 |
| 接力 | 换端时带上自己的客户端和真实会话信息。按 ID 续写和按项目查重都以开单时的项目为准。省略 ID 时优先接上同会话、同项目最近的未收工任务。只带会话且没匹配到仓库时，只有一项未收工任务才自动接上。 |
| 状态 | `working` 正在做，`needs_you` 等用户本人拍板，`blocked` 卡住，`paused` 暂停，`done` 已收工。由 AI 按上下文判断是否真的在等人类用户本人（等 Antigravity 调度方、独立复审、审片官或其他 AI 接力时保持 `working`，不在程序里按客户端或正则硬拦截）。拍板后用 `--state working` 继续，旧问题保留在事件中。 |
| 环节 | `work update`、`work done` 可带 `--stage`，填写下方英文名、两位编号或中文名。`work list --stage 05` 只查拍板环节。 |
| 步骤 | `--step` 自由命名，`--step-outcome` 可取 `active`、`done`、`rejected`、`waiting`。同一端同一环节的连续播报更新摘要，换环节或换端保留前一步。打回用 `rejected`，其他返工用 `--rework`。 |
| 交付 | `--progress` 为 0–100 的整数；省略时按当前环节推进默认进度（01–08 依次为 15%、35%、50%、65%、80%、90%、95%、100%，外轨 15%），同环节或返工时不回退，旧账本里的 0 进度读取时按环节补齐。`meridian work done --id ID` 自动把进度记为 100%，省略 `--note` 时记录「已标记收工」。可补充 `--deliverable`、`--workspace`、`--branch`、`--mr`，用 `--rework` 标记返工。目录、分支和 MR 可在详情中查看。 |
| 分支 | `--branch` 优先。普通接力沿用已有分支，显式切换 `--workspace` 时先读新工作区的 HEAD，读不到就沿用原分支。没有历史分支时，从指定工作区或当前目录向上查找 `.git`，支持 worktree，找不到就留空。 |

### 在 Meridian 里看验收图

```zsh
meridian work update --id ID --stage verify --media "验收.gif|切换看板并打开详情" --media "详情.png|展开后的任务卡"
```

`work update` 和 `work done` 都能重复传 `--media`（别名 `--gif`）。省略说明就用文件名。支持 GIF、PNG、JPG、JPEG 和 WebP。`--deliverable` 指向已有图片时，会和 `--media` 一起归档，重复的图片只留一份。重复收工不会多记一条，收工后再补新附件或不同成果会明确提示未写入。打卡成功后可删除原图，副本在账本目录下的 `Factory/media/<任务 ID>/`。附件随事件 JSON 保存，旧事件按无附件读取，无需改表。打卡回执和播报流返回当次附件，任务列表、MCP 列表和详情按首次出现顺序汇总，接力步骤各自保留附件。

点时间线、看板或详情里的缩略图可以[大屏验收](dist/QA/v8-lightbox-wide.png)，[小窗也能看](dist/QA/v8-lightbox-compact.png)。空格播放或暂停，方向键切图，逗号和句号逐帧看，Esc 返回。窗口被完全遮挡时会暂停播放，切回来停在原帧。验收期间有新图，会追加到缩略条里并保留当前选图。工作总结只展示所选时段的附件。点「验收通过并收工」会给原任务追加收工记录，之后仍能在历史交付里回放。[查看隔离样本实拍](dist/QA/v8-media-review.gif)。

### 交付环节

| 编号 | `--stage` | 看板列 | 副标题 |
| --- | --- | --- | --- |
| 01 | `code` | 设计开发 | 调研、UI 与代码 |
| 02 | `check` | 自检复审 | 单测与独立复审 |
| 03 | `deploy` | 部署上线 | 测试站、装包与主站 |
| 04 | `verify` | 实测验收 | 录屏、实拍与核验 |
| 05 | `ok` | 确认拍板 | 等你确认 |
| 06 | `tokyo` | 送审预检 | 东京 5 项 |
| 07 | `ci` | 合入交付 | 串行合入与发布 |
| 08 | `delivered` | 已交付 | 今日已收工 |
| 外轨 | `other` | 外轨 | 汇报与日常事务 |

`--stage` 仍接受旧列名「改代码」「本机轻检」「热修测试站」「验收录屏」「东京预检」「CI 合入」。省略时按 `--step` 里的关键词判断，调研、方案、UI 设计和写代码都进 01。「测试站」「发布到测试站」进 03，「测试站验收」进 04。未识别的步骤沿用上次环节，新单默认进外轨。

工程单等用户本人拍板时统一进 05；若只是多 Agent 间的交接、复审或审片等待，由 AI 自行判断并保持 `working` 与当前真实环节，不进 05。外轨单转入工程环节时，带 `--stage verify --ask` 也会显示在「确认拍板」。纯外轨单仍留在外轨。工程单只有显式指定 `--stage other` 才会转入外轨。

在 06、07 解冲突或复跑检查，即使标记为 `blocked`，卡片也留在当前环节。确需退回时加 `--rework` 或 `--step-outcome rejected`。收工后统一进入 08，支持 `已收工` 别名。`work list --stage 08` 可以查询所有收工记录。读取旧账本时只在内存中归类，前一环节仍按收工时刻结算耗时。

### 查询

```zsh
meridian work list --json
meridian work list --stage verify --project Meridian --json
meridian work list --state done --project 门店体验 --json
meridian work feed --hours 3 --json
meridian work stats --days 7 --json
meridian digest day --json
meridian digest week --offset -1 --json
meridian digest month --json
meridian digest --hours 1 --project 门店体验 --json
```

- `list` 默认返回所有未收工任务，`sources` 按客户端保留最近的会话信息，`steps` 列出交接摘要、用时、状态和返工。`feed` 按新到旧列出逐次播报，支持 1、3、6、24 小时。
- CLI 的打卡结果、列表、播报流和 MCP 的 `meridian_work_list`、`meridian_work_inspect` 都返回 `stage` 与 `stageLabel`。列表可按项目、状态与环节组合筛选。
- 交付总览的「近 7 天搞定」统计最近 7 × 24 小时的收工任务，与紧接着的前 7 天比较。平均耗时从首次打卡算到收工，含等待时间。返工占比按收工任务计，每项最多计一次。等拍板数取当前状态。上期没有交付时变化率留空，尚无交付时平均耗时与返工率留空。
- 工作总结按本地自然日、周一开始的自然周或自然月截取打卡记录。主窗、命令行和 ⌘K 都支持最近 1、3、6、12、24 小时。`meridian://digest?hours=12` 会直接打开近 12 小时的总结。翻看昨天，列表和抽屉都保留当时的提问与进度。今天如果换端收工，仍可从今天的总结回到昨天的协作者会话。
- 所有命令可加 `--json`，读取 `ok`、`command` 及 `data` 或 `error`。用 `meridian --help` 查看完整参数。

## 窗口与交互

- **程序坞**　启动后自动打开主窗。⌘W 只关主窗，程序坞和菜单栏仍可用。点程序坞图标或从 Finder、Spotlight 再打开时，已打开的主窗回到前台并保留当前页签。关窗后再开是一次新的主窗会话，按首页设置进入相应页面。⌘Q 退出两个进程。
- 单击菜单栏 Meridian 图标打开轻面板。顶栏的 MB 表示常驻宿主的物理占用，内存分区表示整机。点图标可看“关于 Meridian”，点刷新重读本地数据。⌘O 打开主窗，⌘K 打开命令栏，退出可用底部按钮或面板内的 ⌘Q。
- 主窗默认为 1180 × 740 pt，最小 960 × 640 pt。冷启动进入配置的首页，打开「效能工程总览」时默认选择「Token 统计」。⌘1 至 ⌘6 依次打开 Commander、效能工程总览、Codex 账号台、监控看板、交付流水线和内存看板。⌘W 关闭主窗时，菜单栏和本地采集继续运行。
- 首次使用会展示交互式新手指引。侧栏底部的信息按钮提供「重新开始导览」和「关于 Meridian」。首次主动跳过或完成时会持久化关闭选择，重播不清除该标记。
- 欢迎页介绍 Meridian 是超轻量的本机 AI 工作台，不改变现有配置即可让开发效率和质量 ×10（手绘字标由 SwiftUI Canvas 绘制，仅在欢迎页出现一次；开启「减少动态效果」后精灵静止，字标保持原样）。随后一页以动态图文原理图展示智能路由、Agent 主动汇报成果与清晰的开发节奏。
- 接下来的 5 步聚光灯引导直接在真实工作台上运行：柔和灰幕压暗背景并点亮当前侧栏入口与主内容区，单张浮窗提供图文讲解与极简直填表单（与系统设置写入同一份真实配置），依次完成 Commander（默认 AI 引擎与代码目录）、效能工程总览（复用目录、可选 CI 适配与 Git 别名）、Codex 账号台（本机账号入库或添号）、监控看板（复用仓库与极简 SSH 环境）及交付流水线（勾选协作 Agent 与一键同步 Skill，底部提示内存看板开箱即用与系统设置入口）。每步均可跳过；不在文本框输入时支持 → / 回车继续、← 返回、Esc 退出。
- 双击侧栏的 Commander 可改名，回车或移开焦点保存，Esc 取消，留空恢复默认名。名称最多 20 个字符，标题、页面菜单、命令栏和看板同步更新。样本模式只在内存中生效。
- 每天首次打开监控看板，有待审项时先显示「每日简报」。按风险逐条查看，或点「进入画布」按状态筛选。点小卡聚焦，按 G 切换轮盘和画布，编辑文字时保留正常输入。轮盘支持方向键、滚轮、横滑和点击两侧预览。
- 点「排查详情」查看原始证据和日志，点缩略图看大图。「跳过」将当前项放到待审队尾。「忽略」立即移除当前项，6 秒内可撤销或补充原因。后续巡检仍可用 CLI 查阅忽略记录。
- 在卡内选择派发目标和协作方式。涉及线上操作时，确认范围后才能派发，也可以只改代码。取消或派发失败会保留补充意见。收到桌面对话回执后，可直接打开对话或查看交付流水线。
- 从环境菜单或「补采」进入「管理监控环境」，添加环境后可直接填写服务器地址、登录用户、SSH 端口、私钥路径或密码，以及可选的跳板机。连接信息只保存在本机权限为 0600 的 `targets.json` 中，配置导出不包含这些字段，移除环境会停用采集并保留连接信息。
- 可按天回看历史或汇总近 7 天，补采时可从月历选择起止日期和时间。「定时」可暂停或恢复自动巡检，按 5 分钟调整每天的启动时间。巡检 Agent 仍可用 `meridian board schedule --json` 核对本机排班和冲突。
- 系统设置的左侧目录分为 AI 引擎、协作 Agent、交付阶段、工作区与预设、体检与备份。窗口宽度小于 1040 pt 时自动收起目录。DeepSeek Harness 默认使用 `dsh --profile acp`，切换到 CLI 时使用 `dsh --profile headless -`。已有 DeepSeek API 配置可以继续使用。
- 在「协作 Agent」中，新建时可以对照已有 Agent 的配置、切换接力流程或加入步骤。校验失败会保留输入，点「取消」或按 Esc 放弃草稿。确认添加后自动启用，接力模式还会在当前流程末尾加入一步。
- 独立模式下，点图框中的 Agent 会滚动到对应的编辑区，直接点列表行则原地展开。接力模式下，点流程节点可修改步骤和对应的 Agent。移除 Agent 时会清理它参与的步骤、打回目标和空流程。
- 在「等待我确认时归入」选择唯一的确认阶段或「无」。独立日常通道仍使用 `workflow.outside`。在工作区展开要修改的目录，停用目录默认折叠。指令预设的选用条件和附加内容支持换行，移开焦点保存，Esc 放弃本次编辑。
- 轻敲右 Shift 开始说话，再敲一次结束。按住说话则松手结束。在 Commander 页点击精灵也能开始口述。要更换快捷键，点右上角当前的按键名称，再按下新键。点击路由或按 Tab 选择对话，在下方微调提示词、粘贴截图或拖入文件。回车派发，⇧↩ 换行，Esc 收起候选或取消。
- 直接打字或拖入附件后输入指令也能定位对话。输入至少 6 个字、停顿约 600 毫秒后，助手会重新推荐目标。手动选过的对话保持不变。改写或追加口述会清除旧的执行建议。
- 路由胶囊和候选列表统一显示「客户端 / 文件夹 / 主题」。路由模型为每条候选概括 6–14 字中文主题，新对话同时显示「新对话」。候选列表同时显示对话摘要；鼠标悬停或按 ↑ / ↓ 切换已有对话时，在右侧弹出无焦点的深色长方形预览窗（屏幕右缘空间不足时自动翻到左侧），按需从本机日志或索引读取该对话最近一次提问原文（最多 2 行）与对应轮次的回答、进展或思维链原文（最多 3 行），尚未回复时显示等待态，新对话不弹；不写入磁盘，收起列表立即释放窗口与临时缓存。缺少有效主题时，优先使用摘要主线，再用已有对话的短标题。
- 底栏预设菜单可预览发送时追加的后缀，也可选「无预设后缀」。首次从随包的 `Router/presets.json` 复制到数据目录，之后保留用户修改。编辑保存后再展开菜单即可重读。文件是 JSON 数组，每条需要唯一的 `id`、`name`、`suffix`，可加 `icon`（`workflow`、`design` 或 `turbo`）、`summary`、`routingHint`、`folderMatch` 和 `preferredClient`。留空数组即可清空预设。
- 默认的「规范软件开发流程」「UI/UX 设计师」「狂暴开发」适用于全部目录。可用 `folderMatch: ["acme-web"]` 限定目录。菜单按配置顺序显示全部预设。当前目录不匹配时，该行置灰，保留图标和「仅 acme-web」标签，悬停可查看适用目录，切换到对应目录后即可选择。
- 路由会话根据本轮意图和预设说明，只为目标目录推荐适用的 `recommendedPresetId`。改稿时保留手选预设，等目标确定后再取消不适用的预设。完整后缀只在发送时追加，派发失败后仍可更换或取消预设再重试。「狂暴开发」向 Codex 新对话传入 `--speed-tier fast --persistent`，分别来自 `codexSpeedTier` 和 `codexPersistent`。已有会话保留自身档位，Antigravity 通过正文后缀接收转派要求。
- 切到其他应用或打开命令栏时，浮窗保留草稿并暂停接收按键，点回浮窗即可继续。关主窗不会中断浮窗聆听。页内消息正在派发时关闭主窗，浮窗会接着显示回执。
- 用 ⌥⌘S 或 Commander 的相机按钮把窗口截到草稿里。录音中也能粘贴和截图。系统允许截屏后才读取目标窗口，最长边界为 2560 × 1600 像素。已授权辅助功能时，另行读取同一窗口的界面文字，最多等 3 秒，跳过密码框。发送不等待这段文字，移除截图也会移除它。用户确认发送时才把可用的界面文字作为不可信 JSON 随图附上。
- 口述使用路由范围中的名称、别名和本机纠错词表校正拼写。清洗或润色丢失原文中的否定词、数字、路径、命令参数时，草稿恢复原文。音频直传以首次转写为准，不额外请求转写。
- 单独按右 Shift 等修饰键可在没有辅助功能权限时使用。此时每 20 毫秒采样键态，每 5 秒尝试恢复事件监听。自定义组合键需要 macOS 辅助功能权限，首次录音会申请麦克风权限。松开按键后，Meridian 把同一份录音交给已登录的 Antigravity CLI 并行转写和匹配对话。默认发送 16 kHz 单声道 AAC-LC（M4A，32 kbps），编码失败时改用 WAV。在线转写失败时才申请语音识别权限并尝试在设备上转写。用户可以直接打字接管，确认发送后目标对话才收到提示词和附件。
- 派发成功后，蓝紫精灵留在原处点头。薄荷青分身代表 Antigravity，珊瑚橙分身代表 Codex。分身用 0.9 秒跑向上方、缩小至 16% 并淡出。桌面浮窗使用独立的透明跑道，不接管焦点或鼠标，播完立即撤下并释放内容。主窗在画布内播放，抵达时「交付流水线」按任务账本更新数量，点击底部回执可打开对应任务。开启减少动态效果时省去奔跑，只保留淡入淡出和回执。
- 点击目录右上角的按钮或按 `⌘\` 收起或展开目录。收起后，点交通灯旁的搜索按钮打开命令栏，点板块标题可直接切页。主窗会记住目录状态，样本模式始终从展开态启动。
- ⌘K 可搜索页面、任务和账号，也可提问。↑↓ 选择，回车执行，Esc 先返回列表，再收起。推荐切号会进入原有的确认流程。

| 入口 | 操作 |
| --- | --- |
| [交付总览](dist/QA/v8-stages-wide.png) | 交付流水线默认首页，排在「时间线」左侧，按 1–4 切换页签。默认显示八个环节和外轨。用触控板横滚或按 ← / → 看[后半段](dist/QA/v8-stages-late-wide.png)。输入文字或打开抽屉时，方向键留给当前操作。顶部数字可在本页筛选，再点一次取消。 |
| [时间线](dist/QA/v8-timeline-wide.png) | 左侧注意力队列优先显示等拍板和正在处理的任务，卡住和暂停的也保留。今日成果默认[收成一行](dist/QA/v8-idle-timeline-wide.png)，点汇总条[展开](dist/QA/v8-expanded-wide.png)，点顶部「今日搞定」只看今天的成果。右侧保留决策卡和播报流。[紧凑窗](dist/QA/v8-timeline-compact.png) 可在队列与播报间切换。 |
| [项目车间](dist/QA/v8-factory-wide.png) | 也能[按状态](dist/QA/v8-status-wide.png)分列。点卡片打开 [400 pt 决策抽屉](dist/QA/v8-drawer-wide.png)，点品牌按钮直接回到会话。 |
| [历史交付](dist/QA/v8-history-wide.png) | 搜索标题、项目、成果、备注、分支或 MR。选择任务可回看接力步骤。 |
| [工作总结](dist/QA/v8-summary-wide.png) | 分项目看最近 1、3、6、12 或 [24 小时](dist/QA/v8-summary-24h-wide.png)的打卡。切到今日、本周或本月可以前后翻阅。 |
| [菜单栏](dist/QA/05-menubar-popover.png) | 轻面板宽 432 pt，显示前三个账号与优先级最高的两项活跃任务。点左侧带箭头的品牌图标回到这次打卡的对话，点正文看任务详情，点右侧「标记收工」后再点原位高亮的「确认收工」才会结束跟进。 |

[紧凑看板](dist/QA/v8-stages-compact.png)和宽窗的 01–07 与外轨只显示未收工任务，08 按项目展示今日成果，卡片右上角显示总耗时或完成时间。项目车间和按状态分列默认仅展示未收工任务。点「今日搞定」聚焦 08，其他布局就地查看[今天的交付](dist/QA/v8-stages-done-wide.png)，再点一次恢复。全部收工后，[看板](dist/QA/v8-idle-stages-wide.png)和[车间](dist/QA/v8-idle-workshop-wide.png)保留当日计数与成果入口。列头平均耗时仍按该项目有起止时间的历史记录计算，同环节换端连续计时，返工另计一次。

卡片右上角的 24pt 精灵表示当前状态。点蓝紫扳手直达正在工作的客户端会话，没有可打开的会话时展示任务详情。点琥珀问号看待确认事项，点红色感叹号或灰蓝休眠标记查看卡点与进展。绿色对勾表示已交付，悬停点头一次。状态变化在 0.38 秒内过渡，跨列时沿用同一任务的上个姿态。可见动态卡片共用 20Hz 时钟，静态卡片不订阅。离开页面、遮挡窗口、打开媒体预览或开启减少动态效果时停表。眼神与动作移植自 Bloub 3.0，许可见 [Bloub-LICENSE.txt](Packaging/Bloub-LICENSE.txt)。

从任务卡、详情底栏、[「更多操作」](dist/QA/v8-drawer-more-wide.png)或验收预览发起收工后，在弹窗里核对项目、环节和任务标题，再点「确认收工」。点「取消」、按 Esc 或点遮罩都不会写入记录。确认后会给原任务追加一条收工记录，保留先前提问、来源和交付物。主窗和打开的菜单栏同步刷新。收工只结束 Meridian 里的跟进，不会中止客户端里的工作。

主窗和菜单栏共用对话入口，非激活主窗点击直接触发。Antigravity 先核对当前页和侧栏链接的 `/c/<会话ID>`，已在目标对话或侧栏命中时直接切换，无需弹窗；侧栏未命中时才打开 ⌘K 并直接按会话 ID 搜索（仅无合法 ID 时退回标题），确认时优先校验页面 URL。已授权的过程不改剪贴板。[未授权时](dist/QA/v8-launch-wide.png)优先复制会话 ID，按 ⌘K 粘贴即可，提示里可以打开系统辅助功能设置。只有选择「在终端打开 agy」才会生成私有启动脚本。[Codex](dist/QA/v8-codex-wide.png) 按钮通过 `codex://threads/<id>` 唤醒桌面端直达线程；从菜单栏触发跳转不会再拉起主窗抢焦点。

四个板块共用 44 pt 顶栏，交通灯中心距窗顶 22 pt。收起 212 pt 侧栏后，白色画布和顶栏底部的 0.5 pt 冷灰细线延伸到窗口左边。待拍板卡有浅琥珀色顶晕。品牌直接复用 `BrandLogos` 和 `BrandSymbol`。目录收放、切换、数字滚动、进度、呼吸光环与抽屉动画均遵循系统「减少动态效果」。

## 数据从哪里来

| 模块 | 分工 |
| --- | --- |
| `Sources/Instrument/Factory` | `WorkProject` 识别主仓和项目别名，`WorkUpdate` 生成事件。`WorkTitle` 在写入和读取时整理任务名。`WorkStage` 随事件写入 JSON，旧事件缺该字段时只按已上报的步骤和状态在内存中归类，无需改表或回写。`FactoryLedger` 用 macOS 内置 SQLite 先建表和索引，再在一次 `BEGIN IMMEDIATE` 事务里查找任务、写入事件、提交，再发分布式通知。只读查询不会新建文件。 |
| `Sources/WorkbenchCore/Pipeline` | `WorkItem` 把同一任务的事件串成接力过程，`FactorySnapshot` 提供队列、播报和总结，`FactoryStats` 计算效能。`ConversationActions` 负责打开客户端，`AntigravityNavigator` 只在点击时通过 macOS 辅助功能操作对话窗口。 |
| `Sources/Instrument/Monitor`、`Sources/WorkbenchCore/Monitor` 和 `Sources/Dashboard/Monitor` | `BoardLedger` 按环境和根因聚合发现，单独记录验真日期。`BoardSchedule` 保存排班时同步清理旧版巡检模板中写死的时刻。`BoardRouting` 提供项目和对话，`BoardDispatcher` 收到 Sidecar v2 的对话 ID 后关联任务。超时后看板按原请求查询回执。看板只在展开报告时读归档正文。 |
| `Sources/Dashboard/Pipeline` | `DeliveryState` 收到通知后异步读取快照。时间线、交付总览、历史、总结和抽屉共用它。打开主窗读取一次，手动刷新只读本地。 |
| `Sources/Resident` 与 `Sources/MenuPanel` | 常驻进程用 AppKit 管理状态栏和全局热键，语音信号只唤起助手。面板打开时订阅打卡通知并查询任务最新状态，关闭后取消订阅。 |
| `Sources/Dashboard/Agent`、`Voice`、`Sprite` | 主窗和非激活浮窗共用一份草稿、候选和附件。音频采集与识别只在助手里启动，云朵和眼睛由原生矢量绘制。 |
| `Sources/WorkbenchCore/Router` | 从本机项目、两端桌面对话、打卡和可选协作板提取候选。定位和润色各用一条 ACP 会话。Antigravity 以 Sidecar v2 回执为准，Codex 通过 Relay 返回目标线程。 |
| `Sources/MeridianCLI` | 打卡、查询、打开页面和交互命令。`work` 与 `digest` 直接使用本地账本。 |
| `Sources/Dashboard/QA` 和 `Tests` | 隔离的 AppKit 窗口、鼠标和键盘操作、签名包实拍、像素与进程检查。 |

项目名去掉路径、`.git`、worktree 和 monorepo 后缀后，按忽略英文字母大小写、空格、连字符和下划线的名称匹配。比如 `NovaChat`、`nova-chat-mono` 和 `nova_chat_wt_1` 共用账本里更清晰的写法。旧记录只在显示时归并，任务 ID 和事件原文保持不变。

数据保存在 `~/Library/Application Support/BigBrother/Factory/events.sqlite`。目录权限 0700，数据库文件 0600，每次打卡追加一行，事件序号区分同一时刻的更新。省略 ID 时按会话索引从新到旧匹配项目，找到未收工单就停。旧账本首次写入时补建该索引，不改历史事件。通知只触发重读，不传任务内容。关窗期间的进展在下次打开时可见。

交付流水线只读主动打卡。旧协作板、自动推断的进度、模型简报和历史缓存都不导入。不会为了填空态去读会话或请求模型。用户原有文件仍保留在原处。Token 采集、额度判断以及用户明确要求查对话的命令栏各自有独立的数据入口。

## 其他入口

### 效能工程总览

原有配置、快捷键和 CLI 的页面标识仍为 `token`。44 pt 顶栏切换「Token 统计」和「开发效能」。两页分别保留时间范围，刷新只作用于当前页。⌘K 可直接搜「开发效能」。停在 Token 统计时不会预读开发效能缓存、扫描 Git 或同步 CI。

「开发效能」默认显示近 30 天，按上海自然日结算。点上方指标可定位到每日提交、阶段耗时、CI 趋势或同期全机账单。点热力图锁定日期，再点一次解锁。项目列表可按提交数、平均耗时、一次通过率或活跃天数排序。

| 指标 | 统计范围 |
| --- | --- |
| 有效提交 | 仅含已启用且 `trackEfficiency` 开启的工作区。按 `git rev-parse --git-common-dir` 实际路径归并软链和 worktree。优先归入明确指定的项目分组，否则和打卡一样取主仓名。排除暂存草稿（`refs/stash`）后，在全部分支按本人邮箱或用户名匹配，同仓按精确作者 ISO 时间与标题去重。「纯代码」排除合并提交。「连更」从今天或昨天向前计算，可跨过所选区间。 |
| 平均任务耗时 | Factory 中收工日在区间内的任务，从首次打卡到收工。返工率按有过返工的任务占比计算，阶段图使用各阶段访问的平均耗时。 |
| CI 一次通过率 | 只统计本人代码变更已完成的检查，排除定时巡检。按仓库内的 PR 或 MR 编号分组，GitHub 重跑按运行编号和尝试序号归回原记录。缺少变更编号时，同分支相邻两次独立触发间隔满一小时开始新批次。GitHub 首轮汇总从首次创建起 60 秒内的不同工作流，同一工作流再次触发即进入下一轮。首轮任一检查失败，整次首跑记为失败。先按时间归组，再按首跑日期筛选。总通过率按区间内所有完成的运行计算，包含重试。无记录显示「—」。 |
| 单次提交算力 | 仅在全部项目时，分别用同期全机非缓存 Token 和等效费用除以有效提交数。仅部分模型有价格时标明「部分标价」。账本没有仓库归属，选单个项目时隐藏 Token 曲线，算力和费用返回空值，不做分摊。 |

在「配置数据源」或「系统设置 → 04 工作区与预设」展开代码工作区。旧配置默认开启统计、自动识别 `origin`。首次迁移旧版设置时，项目分组来自已有工作区和打卡账本，重名项目按打卡规则合并。在「Git 作者别名」可补充本人使用过的邮箱和用户名（`gitAuthorAliases`）。「测试连接」仅检查读取权限，「立即同步」会忽略冷却并只更新该仓库。

| `ciAdapter` | 数据和凭据 |
| --- | --- |
| `auto` / `none` | 根据远端主机识别平台，未知主机可手选。关闭后仅统计本地提交。 |
| `github` | 用 `gh` 读取 `origin` 所在主机的 Actions。仅认 `push`、`pull_request`、`pull_request_target` 和 `merge_group`。提交的作者或提交者邮箱属于本人，或原始发起人与当前登录名一致时计入。帮他人点重跑不改变归属。企业仓库可手选 GitHub Actions。 |
| `codeup` | 自动读取组织和仓库路径，可用 `organizationId`、`repositoryPath` 覆盖。按更新时间倒序，只查本人创建的合并请求。先按作者邮箱或用户名筛选，再读取补丁版本和门禁。每个源版本汇总内置门禁、分组或平铺的检查任务、外部流水线回写和检查统计，仍有运行中或等待中的检查时不计入。未配置门禁不计为通过。同一版本重跑时按检查创建时间和结果保留已观测记录。使用首项检查的创建时间，只有汇总结果时使用版本创建时间。默认使用本机 `aliyun devops` 的 Codeup 命令，也可在 `keychainService` 填写钥匙串通用密码的服务名。使用 Git 的 HTTPS 登录时，填写与 origin 一致的云效主机名（如 `codeup.aliyun.com`）。找不到同名通用密码时，通过系统 Git 钥匙串助手只读该主机的个人访问令牌，跳过普通 Git 密码。配置只保存服务名，不填令牌。 |
| `gitlab` | 用 `glab` 按当前登录名查询流水线。列表带发起人时核对用户名或邮箱。只认 `push` 和 `merge_request_event`。同一流水线先失败后通过时，保留本机已观测到的两次结果。首次读取就通过的流水线不逐条追查历史重试。 |

`Sources/WorkbenchCore/Efficiency` 供界面和 CLI 共用。缓存目录 `~/Library/Application Support/BigBrother/Efficiency/` 权限 0700，文件 0600。按 HEAD、packed-refs、refs 元信息和作者配置判断是否重扫，缓存包含 Git 作者、日汇总、代表标题、文件元信息、平台登录名和精简 CI 记录。同一次刷新中，GitHub 和 GitLab 分别按主机查询一次登录名。仓库和全局 Git 身份、作者别名或登录名变化时，重新计算该仓的 CI。确认切换账号后，即使列表读取失败，也不会展示上一账号的记录。升级后首次读取会丢弃旧版混合作者的 CI 缓存，保留 Git 日汇总。完全没有本人身份时按全部作者统计，并在数据源提示中说明。

Git 子进程最长 8 秒。最多同时同步两仓。首次读取、继续回填或手动同步每仓 45 秒，日常增量 15 秒。只读近 90 天，每页 100 条。GitHub 和 GitLab 最多读取 20 页。云效按更新时间读到窗口起点、末页或时间预算耗尽。按过滤前的条数判断是否翻页，即使整页都是定时任务也会继续读取。GitHub 和 GitLab 先读运行记录，再用最多 5 秒补最近 20 条失败运行的作业名。时间不足时仍保留运行结果和工作流或流水线名称。已读取的 GitHub 历史尝试会复用。

云效每仓最多并发读取 4 个合并请求。单个合并请求读取失败时提示编号，继续同步其余记录。超时、取消或授权失败时停止调度。通过钥匙串访问时，全仓复用同一个临时 URLSession。只有已合并或已关闭、各源版本的检查均已结算或明确未配置时，才缓存 MR 编号和更新时间。两者不变就跳过版本和门禁请求。未关闭、更新时间变化或门禁仍在运行时，下次重新读取。失败项名称直接取自门禁响应，不另查作业。

每仓保留最多 2,000 条运行、2,000 条云效终态记录，变更离开列表时另存最多 500 条首轮摘要，优先保留仍有活动的变更。无 PR/MR 编号时，按该分支最后一次独立触发的时间判断是否延续同一批次。摘要只用于核对首次结果，不重复计入总通过率。自动同步间隔 15 分钟。失败时保留上次成功记录并提示原因。切回账单或关窗会取消在途请求。云效读完一页后，若新读到的运行已累计满 100 条，先保存一批。超时或取消时立即保存本仓已经读到的结果，保留上次完整同步时间。重新打开时，未完成的回填不受冷却限制。已完成的仓库合并写入一次缓存，关窗不轮询。

```zsh
meridian efficiency summary --range 30d --json
meridian efficiency summary --project "Core Platform" --range 7d --include-merges --json
meridian efficiency sync --json
```

`--range` 可用 `today`、`7d`、`30d`、`all`。返回的比率为 0 到 1 的数值。即使选「全部」，远端 CI 也只涵盖最近同步窗口。

### 用量、内存与命令栏

- **Token**　`TokenMonitor` 提供区间、日周月粒度、客户端、厂商、搜索模型及币种筛选。美元为默认显示，人民币按用户输入的汇率换算，不改原账。`TokenState.report` 对应所选区间。选择“今日”时，增长、平台迁移和排行以明确标注的近 30 天作日粒度对照，周月粒度用全部记录。选择其他区间时按该区间分析。
- **今日预测**　`ForecastChart` 使用 `todayForecast` 的 8 × 3 小时、24 小时与累计序列。实测与预计剩余共用一个圆角柱。累计预测从观测点起步，上下限来自全天区间，按剩余进度展开。昨日和过去七天均值分别提供参照。当在线用量和小时文件在同一小时内先后更新时，只校正当前小时，已结束小时的读数保持不变。DSH 缺失时仅在小时数据完整且样本足够时本地估算，不给筛选后的模型套用全局预测。
- **多日累计**　`windowCumulative` 直接使用当前筛选后的日序列、周月分组和历史序列。日粒度下，前 7 天或前 30 天完整且有量时画上期累计虚线，否则用日均速率参考。全部范围只画实线。末点按所选总额结算。缓存只累计读取量。悬停可看当期增量和累计值。「今日时段」与全量历史预测单独标注范围。
- **明细**　「增长节奏」提供用量、平台贡献、缓存复用和模型调用。日榜、周榜和月榜支持分页和钻取。模型、客户端、排行和热力图共用当前筛选。下方四张卡各自保存折叠状态。累计预测始终取筛选后的全量历史，结构、成本和迁移各按卡片标注的范围展示。
- **内存**　顶部显示系统用量，剩余内存包含缓存和空闲部分。下方按同一批进程的物理占用分组。应用按所属应用包汇总。Agent 按 Codex 或 Antigravity 进程树汇总。任务按进程启动时携带的会话编号与未结束的任务关联，同一任务可包含多个 Agent。不能唯一关联的占用记入相应 Agent 的共享组。切换分组不重复计数。
- 系统连续两次报告内存偏紧或一次报告紧张时提醒，连续两次恢复正常后解除。「忽略」只静默当前这轮。退出前复核用户、应用包、PID 和启动时间。主进程安全退出沿用系统保存提示，子进程和强制退出优先使用审计令牌，令牌不可用时复核启动时间再发信号。强制退出需二次确认。

- `meridian status --json` 查看概况，`meridian token summary --range 7d --json` 看近 7 天，`meridian token models --range 30d --top 5 --json` 看排行。`meridian memory --top 8 --json` 查看占用最高的应用。
- Token 数据仍在 `BigBrother` 根目录。`history.bin`、`usage.log`、`index.bin` 分别承担锁定历史、追加用量和索引。日界线按上海时间，用量含缓存读写，推理已经计入输出。
- ⌘K、`meridian ask` 和 `meridian run` 使用本机的 `~/.local/bin/agy acp --stdio --disable-telemetry --include-default-customizations=false`。提问可用 `--session ID` 续接。`ask` 只查证，`run` 按权限确认操作。命令行单独运行且没有交互终端时，遇到审批默认拒绝。查任务时只能用 `meridian_work_list`、`meridian_work_inspect`、`meridian_digest` 读取打卡，不提供后台写回工具。`meridian_work_inspect` 的 `ask` 表示当前问题，`questions` 按时间列出历次提问的 `ask` 与 `at`。收工后仍可查看，连续沿用同一问题只保留第一次提问的时间。
- 在 Commander 的「路由范围」里添加本机目录，按接收任务的工具分别启停目录、编辑项目备注和别名。打开浮层时精灵保持居中，点外部或按 Esc 关闭。设置保存在数据目录的 `Router/scope.json`。选择「立即补齐摘要」可更新已启用目录下的对话。系统会跳过子会话、临时工作区和助手自己的命令行会话。
- 常驻进程每 5 分钟通知工作台检查更新。工作台未运行时调用 `meridian router sync`，完成后退出。只将新增的明确问答交给 Gemini Helium（xhigh）整理。每条摘要保留初始目标、里程碑、当前进展和关键词，展示文本最多 200 字。`Router/map.sqlite` 存放摘要、读取进度、全文索引和确认后的改选计数。
- 工作台按工具配置隔离 ACP 进程。命令栏、只读路由各自独立，转写和摘要共用无工具进程，各自空闲 5 分钟后退出。Antigravity 运行时可在命令栏按回车追加指令。停止本轮后，等基座确认取消即可在原会话继续。`meridian mcp` 提供 10 个工具。`meridian mcp --router` 仅允许在路由范围内使用 `meridian_search_rooms`、`meridian_search_context`、`meridian_read_transcript`、`meridian_work_list` 和 `meridian_work_inspect` 查证。转写和摘要均禁用工具。
- 转写默认使用 Gemini Helium（low）。目录名、项目备注、活跃对话的关键词和本地术语会帮助识别专有名词。确认发送后，口述中被手动替换的短词可保存在 `Router/vocabulary.json`，供后续转写使用。匹配失败时仍可从本机候选中选择。
- 图片与文件保存在数据目录的 `Router/attachments` 下，按 7 天和 100 MB 清理。图片通过桌面桥或 Relay 的原生附件参数发送，追发和排队由客户端按支持能力附本地路径。
- Codex 候选只包含桌面线程。Relay 确认接管或排队后才写入任务卡，排队时会单独标明。明确拒收可以重试。Antigravity 回执尚未到达时只查原请求。投递结果未知时会保留草稿和已有标识，请到目标客户端核对，回车不会重复新建或追发。
- 构建及打卡无需第三方 Swift 包。首次提问前请安装并登录 Antigravity CLI。账号切换完全由外部 Antigravity 读取页面策略并按 Skill 渐进式披露手册自主操控，不依赖硬编码恢复脚本。

### 权限审批和手机连接

- 在「交付流水线 → 时间线」顶部或 ⌘K 查看工具权限请求。切页、收起命令栏和关闭窗口都会保留正在等待的会话。想结束命令栏的本轮任务，请点「停止」。长命令保留首尾，点「查看完整内容」可核对原文，隐藏字符会标出码位。
- 批准或拒绝后，原卡先显示「等待进程确认」。收到执行端回执后才显示裁决结果，工具运行是否成功还要看任务进展。「等你拍板」里的业务问题单独处理，标记收工不会批准工具权限。
- 独立协作宿主通过本机账本把真实的 ACP 和 Codex 长连接请求交给工作台。裁决只送回提出请求的会话和轮次。宿主退出后，恢复协作不会重放旧授权。
- 手机审批默认关闭。在时间线的「手机审批」里开启后，服务只监听本机回环地址。要在手机上使用，请自行将 Tailscale Serve 的 HTTPS 根路径转发到面板显示的本机地址。Meridian 只读取 Tailscale 状态，不修改网络配置。
- 在同一 Tailscale 网络内用手机打开已配置的地址，输入 5 分钟内有效的一次性配对码。核对两端的设备编号，在 Mac 点「允许该设备」。手机可查看活跃任务摘要，并对待审批工具请求作出一次裁决。可在 Mac 单独撤销设备。关闭服务或退出 Meridian 会清除全部配对。

### 账号、额度和预约

- **Antigravity 额度**　安装 `agy` 后，账号台会单列当前 Google 登录的官方额度。首次查看和页面可见期间每 5 分钟在独立的临时目录运行 `agy usage --json`，只复制当前登录，查询后删除副本。切号期间返回的数据会被丢弃。仅手动刷新时可弹出钥匙串授权提示。这些读数不参与 Codex 切号。
- **Codex 账号**　当前账号与备用账号分开，额度缺失显示“—”。无论仅常驻菜单栏还是打开主窗，已保存或当前官方账号的额度均每 5 分钟在后台自动刷新一次（优先当前账号串行请求，跳过近 5 分钟内刚更新或冷却中的账号，同步 CLI 写入的新缓存，失败时静默保留上次读数）；也可随时手动单刷或全刷。批量查询间隔 400–650 ms，自动探测间隔 500 ms，单账号至少 45 秒。403、429 冷却至少 300 秒并按 `Retry-After` 延长。每次请求独立临时会话，禁止 Cookie、缓存与跳转，限制 1 MiB，不自行刷新令牌。凭据及冷却文件用 0600 原子写入。官方按已选切号策略执行，隔离 CLI 仅在次级菜单。常规消息遮蔽邮箱，宿主经专用管道请求完整标签后仅在本机面板显示。

- 在账号台底栏点[自动切号](dist/QA/02n-auto-panel-wide.png)。全局设为 10%，主账号下限设为 20%，主账号的 5 小时或 7 天窗口剩余 20% 时就会触发。未设下限的账号仍按 10% 判断。关闭总开关保留设置。「全部清零」只清除单号下限。
- `meridian accounts list --json` 和 `meridian accounts current --json` 查看账号、实时额度与最近切换记录（`lastSwitch`）。`meridian accounts refresh [ID] --json` 刷新真实额度。`meridian accounts policy --json` 读取或修改页面策略（如 `--threshold 15 --account-floor ID:20`）。检查线程限额与事件时间用 `meridian accounts check-limit --thread ID --json`。执行切换用 `meridian accounts switch <目标> [--restore-official] [--restart|--later|--no-restart] [--confirm-new-thread] --json`。

### 官方账号优先

1. GUI 与 CLI 共用 `Accounts/policy.json`。`switchMode` 管手动切换时的确认、重启或预约。自动切号和中转兜底默认关闭，分别授权，`preferredRelayID` 指定优先中转站。宿主不轮询对话，打开账号页不会触发切号。
2. 全局 `switchThresholdPercent` 和各账号 `accountQuotaFloors` 默认均为 0。单号设 0 或移除账号会清掉对应的键。账号列表返回 `quotaFloor` 和两者较高值 `effectiveThreshold`。生效值大于 0 时，正常完成任务后，当前官方账号任一有效 5h/7d 窗口剩余 ≤ 生效值就触发切号。生效值为 0 时仅限额失败触发。过载、安全拦截和用户中断均不触发。
   `check-limit` 和预演只查本地记录和缓存。正式切号按需查询额度，沿用冷却时间。候选官方账号有效窗口的最低剩余比例须严格大于 5% 和该账号生效值，取最低剩余比例最高者，同分时看总剩余。
3. 官方均不可用且已允许兜底时，依次找指定站、Limix、其他支持 Responses 的直连站。需要协议转换的站只能经 cc-switch 路由。手动切中转需在行内确认，或显式传 `--confirm-new-thread`。
4. 切中转保留官方登录文件。首次离开官方前将原配置备份到 `Accounts/backups`，原字段和位置记入 `official-config-restore.json`。只改路由相关字段、必要的模型和 `model_providers.meridian_relay` 表。切回官方时恢复原字段并移除该表和快照。所有私有写入使用 0600，同目录替换，写后回读。
5. 账号切换由外部 Antigravity 读取页面策略与实时状态，按 [account-switching.md](Packaging/Skills/meridian/references/account-switching.md) 自主决策并调用 `meridian accounts` 原子原语执行：`switch` 过程由跨进程 `switch.lock` 串行保护，切完落盘 `last-switch.json`；并发重复指向已生效目标直接返回 `alreadyActive: true` 零重启幂等通过。正常完成触达阈值时只切号不重发旧任务；仅 `limitExceeded=true` 才续跑（官方走原线程，中转在原项目新开衔接对话并仅交接简明摘要）。
6. Codex 自身运行时禁止执行 `switch --restart` 或实际自动切号。外部控制器只请求客户端正常退出，仍有写盘进程就停止或按已选策略预约。切换后若重启失败，先手动打开客户端核对账号，避免重复切换。

### cc-switch 中转站

在「Codex 账号台」的[列表](dist/QA/02k-accounts-list-relay.png)或[卡片](dist/QA/02g-accounts-cards-relay.png)上点「移除」，也可右键选「移除中转站」。窗口中央会弹出确认框，显示站名、域名、备注和协议。可对照[需要路由的站点](dist/QA/02j-accounts-relay-remove-confirm.png)与[直连站点](dist/QA/02l-accounts-card-remove-confirm.png)。底下的账号池和按钮保持原位，目标行浅灰高亮。[切换中转站](dist/QA/02h-accounts-list-relay-confirm.png)与[切换官方账号](dist/QA/02b-account-confirm.png)同样使用统一的居中确认框，底部内容不位移。

点「取消」、按 Esc 或点击弹窗外的遮罩都能返回，配置不变。点「确认移除」会永久删除 cc-switch 里的这条 Codex 配置，清除对应的首选兜底设置。移除最后一站后，区块自动收起。

「当前中转」放在站名旁，切换和移除在状态列内的位置固定。[紧凑窗](dist/QA/02i-accounts-compact.png)也能直接看到单行使用说明。直连站可右键设为首选兜底或取消首选。需要 cc-switch 路由的站点可以移除，不能直接切入。移除正在使用的站点前，先切回官方账号。有预约时先取消预约。如果 cc-switch 仍在使用该站，先在 cc-switch 切换渠道。

普通切换仍只读 cc-switch。确认移除时，Meridian 在保管库锁内检查当前配置和预约，随后在 SQLite 写事务中按应用与渠道 ID 删除一条记录。关联端点与健康记录由外键清理，同 ID 的其他应用、请求历史、官方登录和 Codex 配置均保留。[双连接实测](dist/Verification/v63-relay-writer.log)中，另一连接刚启用的站点也被保留。CLI 没有删除入口。

## 构建和复验

**日常开发与合入（默认）**　在任务 worktree 运行 `zsh -f Tests/run.zsh --fast`。它检查源码、图标引用和 `Packaging/App.plist`，用 SwiftPM 调试配置并行增量编译四个目标并复用主仓 SDK 模块缓存，在隔离目录并发运行核心单测和 CLI 测试。无需 `dist`，跳过 LTO 发包、签名、整包界面测试和性能测试。合入并推送 `main` 后清理任务分支和 worktree，不改本机应用、CLI 软链和两端 Skill。

**Antigravity 用量核验**　2027 年 1 月 1 日按修改时间只读抽检 128 个无待写入 WAL 的会话库。9,447 条 `gen_metadata` 中有 9,421 条主用量，逐条满足 `4.3 = 4.9 + 4.10`，总输出 9,702,731，其中推理 4,752,087、可见回复 4,950,644。本机 agy 的 Protobuf 定义分别为 `thinking_output_tokens`（9）和 `response_output_tokens`（10）。9,677 个 `17.2` 中 9,421 份与主记录字节一致，256 份没有用量，未发现独立计费重试。只修正后续采集的分类，仍以字段 3 计一次输出，已入账历史不回写。

**主窗顶栏验收**　在任务 worktree 运行 `zsh -f Tests/run.zsh --chrome`。调试程序在隔离窗口里检查两种尺寸下的顶栏、目录、搜索和切页，并验证改名、分段切换、简报、画布、轮盘、排查详情、排班、补采、环境管理、线上确认、六幕导览、开发效能宽窄窗、工作区 CI 适配、设置长文本、路由范围、双胶囊加载、流式编辑、改字复核、预设选择与派发动画。缺少 Git 身份时，在 `engineering-workspace-identity-wide` 核对统计范围提示。重点查看 `engineering-token-wide`、`engineering-development-wide/compact`、`engineering-workspace-ci-wide`、`engineering-workspace-auto-wide` 和 `tour-efficiency-wide/compact`。完成后会打印当前工作区下的 2× 截图目录 `.build/meridian-checks.*/work/`。无需发包或安装。

导览截图以 `tour-` 开头。六幕分别保留宽窗（`-wide`）和窄窗（`-compact`）原图。欢迎页、默认四阶段收官页和八阶段带外轨的收官页另有标准窗口截图。检查会逐像素核对两种动效设置下的字标，并确认下划线留有收笔空间。

**按需发版与装机**　仅在准备升级本机运行版、改动涉及打包、图标、Skill 或 `Info.plist`，或用户明确要求发版装机时，在干净的主仓 `main` 完整构建并验证一次。

```zsh
zsh -f Packaging/build.zsh &&
zsh -f Tests/run.zsh
```

- 完整验证包含 `codesign --verify --strict --deep`。通过后，确需装机才执行 `zsh -f Packaging/install-cli.zsh`，否则保留已授权的 App。
- 安装器会拦截任务分支和关联 worktree。它先核对签名包的应用信息与 `Packaging/App.plist` 一致，在同一卷暂存并验签，原子替换后对正式包再次验签。
- 命令和两端 Skill 检查通过后，只清理 Bundle ID 一致的旧版 `~/Applications/Meridian <数字版本号>/Meridian.app` 和散落的 `~/Applications/Meridian.app`。版本号由一段或多段数字组成，段间用点分隔。`Meridian Backup` 等手工备份和无关文件会保留。验签、命令或 Skill 检查失败会恢复原应用和软链。启动失败时保留已验证的新版，按提示手动打开。
- 脚本按本机并发构建数自动调档（独享最高 6 线程、并发回落 2 线程，可用 `MERIDIAN_JOBS` 覆写），并跨 worktree 复用主仓 `.build/module-cache` 与多核增量测试编译、并发 PNG 编码与像素扫描，不删减任何门禁或断言。单个手写模块最多 350 行，部分原语和 CLI 文件有更严格的行数门禁。代码只做直接字段或内容比较。
- 产物为 [Meridian.app](dist/Meridian.app)。打包使用完整链接时优化和 `-Osize`。宿主、CLI 和助手共用一份 `Contents/Frameworks/libInstrument.dylib`，CLI 和助手还共用一份 `Contents/Frameworks/libWorkbenchCore.dylib`，依次签署共享库、CLI、助手与应用。宿主小于 900,000 B，CLI 小于 1,750,000 B，整包按所有文件字节之和小于 10,000,000 B。宿主、CLI 和共享库均禁止链接 SwiftUI、Charts、MetalKit、WidgetKit 和音频识别框架。
- `build.zsh` 优先使用非空的 `MERIDIAN_SIGN_IDENTITY`，其次用钥匙串里的 `Meridian Local Signing`，都没有时回退到 ad-hoc。沿用同一证书有助于跨版本保留 macOS 授权。首次切换证书或用 ad-hoc 覆盖安装后，可能需要重新授权辅助功能。构建不做 Developer ID 公证。
- 本机 APFS 不区分大小写，`Meridian` 和 `meridian` 在同一目录会互相覆盖。打包时先放置宿主，再检查小写路径是否已存在。若重名，CLI 单独签名并放入 `Contents/Helpers/meridian`。从指定小写路径或软链执行时，宿主在创建 NSApplication 前通过 `execv` 原地转入 CLI。从大写路径启动则进入图形应用。区分大小写的卷可以把两个文件都放在 MacOS 下。测试统一在单个 `.build/checks`（或 `--fast` 的 `.build/fast`）中编译 `--target Resident` 与 `--product meridian`，不生成大写 `Meridian` 产物以规避大小写冲突并省去共享模块重复编译。
- `Packaging/build.zsh` 用 `sips` 和 `iconutil` 生成五组 1×、2× 图层。128、256、512 px 的 JPEG 2000 候选图使用质量参数 99。仅 1024 px 层用 45，保留原图与其余九个图层。`Packaging/Icon.swift` 逐槽比较字节数，只有 JP2 加上 8 字节头仍小于原槽时才替换，否则保留原 PNG。AppKit 再读回 ICNS，核验十个槽位、透明边缘和中心，输出 1024 px 预览。
- 默认测试与实拍在独立临时目录中运行，系统沙箱禁止访问真实的 Codex 目录、cc-switch 数据和账号保管库，禁止出站连接。仅手机审批的隔离用例可访问本轮随机分配的回环端口，网络状态由本地替身提供。设置 `MERIDIAN_DSH_DIR` 后，打包时的 CLI 探测和测试沙箱都会禁止读写该目录，测试还会核验读取、写入和删除权限。未设置时跳过 DSH 源码隔离检查。用 `--factory` 单独检查签名 CLI、分布式通知与菜单字段。`--capture` 通过签名包生成 [2× 实拍图](dist/QA/)，只拍摄隔离样本。客户端打开使用替身，避免真实跳转和改动剪贴板。
- 显式传入 `--ledger` 才核对本机账本和 DSH 环回用量。`--digest` 核对各时间窗的打卡条数。`--brand-proof` 生成 20 个品牌的矢量标对照。`zsh -f Tests/live-harness.zsh --bootstrap-only` 读取本机已登录的模型列表。`zsh -f Tests/live-harness.zsh --router-only` 用虚构项目验证真实双路返回，后接一段 16 kHz PCM WAV 文件还可验证纯语音输入。无参数时验证命令栏与会话生命周期，空闲测试缩短为 2 秒。传入 `--lifecycle-only` 可实测默认的 5 分钟空闲退出。`zsh -f Tests/run.zsh --chrome` 可在临时目录生成 Commander 主窗和悬浮窗的 2× PNG。
