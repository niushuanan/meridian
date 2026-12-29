接到实活就用 `meridian` Skill，开工、换阶段、等拍板或卡住时跑 `meridian work update`，验完跑 `meridian work done`。纯问答、只读复审或禁用工具时跳过。
先接单端开单并传递 `data.id`，另一端全程用 `--id ID` 续写，带自己的客户端、会话 ID 和准确标题。同一对话切新单或合车时先收掉旧单。
调研、方案、UI 设计和写代码用 `--stage code`，后续按进展选 `check|deploy|verify|ok|tokyo|ci`，日常汇报用 `other`。录了 GIF 或截了图，打卡时顺手贴上，主人点开就能验收～`meridian work update --id ID --stage verify --media "验收.gif|完整流程" --media "详情.png|关键画面"`。
