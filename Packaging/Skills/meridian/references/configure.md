# 配置 Meridian

先用 `meridian config detect --json` 查看本机能找到的 Agent、基座、用量来源、桌面桥和 Skill。`meridian config doctor --json` 返回同一份诊断。检测到可执行文件并不代表已授权或已连通。

## 首次使用或升级

先看 `meridian config init --dry-run --json`，确认后执行 `meridian config init --json`。只在配置缺失时写入。旧用户沿用原来的流程、项目、路由和排班。新用户从规划设计、执行开发、验收拍板、已交付四步开始。

`meridian config show --json` 返回 `data.config` 和 `data.revision`。可用 `--section workflow` 只看流程，也可用 `--for "$CLIENT"` 查看一个 Agent 的工作范围。分享前检查本机路径和预设内容。

## 修改和回读

只提交用户要求修改的字段。对象按字段合并，数组整体替换，传数组前先保留需要继续使用的条目。可选字段用 `null` 移除。先预演，再沿用刚读到的版本写入。

```sh
printf '%s' '{"home":"pipeline"}' | meridian config apply --stdin --dry-run --if-revision "$REVISION" --json
printf '%s' '{"home":"pipeline"}' | meridian config apply --stdin --if-revision "$REVISION" --json
meridian config show --section home --json
```

版本已变时重新读取，只合并本次改动。`meridian config export --json` 可保存为本地文件。导入前核对路径和命令，先运行 `meridian config apply --file "$FILE" --dry-run --json`。用户明确要求重置后再用 `meridian config reset --section routing --confirm --json`。省略分区会重置整个配置。

| 设置 | 填写方法 |
| --- | --- |
| 基座 | `runtime.providers` 中每项填 `id`、`name`、`driver`。`acp` 和 `cli` 的 `command` 是程序及参数数组。CLI 从标准输入读文本、向标准输出写回答。`api` 填兼容聊天补全的 `endpoint` 和 `model`，凭据只填 `apiKeyEnv` 环境变量名或 `credentialRef` 的 `keychain:条目名`，钥匙串服务名为 Meridian。 |
| 用途 | `runtime.defaultProvider` 指向基座编号。`bindings` 可分别指定 `interactive`、`route`、`polish`、`summarize`。 |
| Agent | `agents` 填稳定编号、名称、适配器、角色和 `skillDir`。命令按参数拆成数组。`launchCommand` 末尾自动追加会话 ID。`dispatchCommand` 从标准输入读取含 `action`、`mode`、`workspace`、`conversationId`、`prompt`、`attachments` 的 JSON，送达后返回 `{"ok":true,"conversationId":"实际会话ID"}`。 |
| 项目与路由 | `projects` 定义项目别名。`workspaces` 填目录和所属项目，`agentAliases` 的键限定可访问的 Agent。`routing` 配置默认接收端、上下文来源和预设。 |
| 流程 | `workflow.stages` 按顺序填写，最后一个是进度 100 的 `terminal`。`collaboration.loops` 中每一步引用已有 Agent 和环节，按需指定独立会话、驳回去向和返工次数。 |
| 监控 | 只配置公开的目标名称、编号、启用状态、目录、派发方式和排班。连接信息留在采集端。改后用 `meridian board schedule --json` 核实实际排班，缺少定时任务时先在调度端启用。 |

修改 Agent 或 Skill 目录后运行 `meridian skill install --target all --json`，再用 `meridian skill check --target all --json` 逐项核实。
