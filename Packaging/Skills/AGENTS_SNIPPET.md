接到实活按 `meridian` Skill 在开工、换环节、卡住或等用户本人拍板时运行 `meridian work update`，验完运行 `meridian work done`。纯问答、只读复审或禁用工具时跳过。
先接单端传递 `data.id`，协作者全程用 `--id ID` 续写，带自己的客户端、会话 ID 和准确标题。等其他 Agent 接力时保持 `working`，只有等用户本人时才用 `needs_you`。
用 `meridian config show --for "$CLIENT" --json` 查询当前协作方式和 `--stage` 取值。录了 GIF 或截了图，用 `--media "路径|说明"` 附上。
