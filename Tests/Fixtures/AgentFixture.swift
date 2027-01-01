import Foundation
@testable import WorkbenchCore

enum AgentFixture {
    static func scopedPreset() throws -> RouterPreset {
        let sample = #"""
        {"id":"web-check","name":"检查网页","folderMatch":["acme-web"],"suffix":"检查网页的布局和交互。"}
        """#
        return try JSONDecoder().decode(RouterPreset.self, from: Data(sample.utf8))
    }

    static func install(at home: URL) throws -> URL {
        let bin = home.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = bin.appending(path: "agy")
        try source.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    private static let source = #"""
    #!/usr/bin/python3 -B
    import base64, json, sys, os
    assert sys.argv[1:] == ["acp", "--stdio", "--disable-telemetry", "--include-default-customizations=false"]
    sessions, prompts = {}, {}
    stopped = mcp = None
    incomplete = True
    last = 0

    def emit(**fields):
        print(json.dumps(dict(jsonrpc="2.0", **fields)), flush=True)

    def answer(i, **result):
        emit(id=i, result=result)

    def update(sid, kind, **data):
        emit(method="session/update", params=dict(sessionId=sid, update=dict(sessionUpdate=kind, **data)))

    def chunk(sid, text):
        update(sid, "agent_message_chunk", content=dict(type="text", text=text))

    def options(sid):
        values = sessions[sid]["values"]
        def choice(k, values):
            return dict(id=k, currentValue=sessions[sid]["values"][k],
                        options=[dict(value=v, name=v) for v in values])
        model = choice("model", ["gemini-4-neon", "gemini-4-hydrogen", "gemini-helium"])
        model["options"] = [dict(group="Gemini", options=model["options"])]
        effort = choice("thought_level", ["low","medium","high","xhigh"])
        if sessions[sid]["role"] == "command" and values["model"] == "gemini-4-hydrogen":
            effort = dict(category="thinking", id="thinking_style", currentValue=values["thought_level"],
                          options=[dict(group="Effort", options=[dict(value=x) for x in ("low", "medium")])])
        return [model, effort, choice("mode", ["default","plan"])]

    def challenge(sid, name, args):
        tool = dict(toolCallId="op-" + sid, name=name, rawInput=args)
        update(sid, "tool_call", **tool)
        update(sid, "tool_call_update", toolCallId=tool["toolCallId"], status="pending")
        emit(id="ask-" + sid, method="session/request_permission",
             params=dict(sessionId=sid, toolCall={"toolCallId":tool["toolCallId"]},
                         options=[dict(optionId="no-"+sid,kind="reject_once"), dict(optionId="yes-"+sid,kind="allow_once")]))

    for line in sys.stdin:
        req = json.loads(line)
        method, p, i = req.get("method"), req.get("params",{}), req.get("id")
        sid = p.get("sessionId")
        if method == "initialize":
            with open("starts","a") as out: print(os.getpid(), file=out)
            print("starting ACP", flush=True)
            answer(i, protocolVersion=2, agentInfo=dict(name="agy", version="1.5.30"), agentCapabilities={})
        elif method == "session/new":
            last += 1
            sid = str(last)
            role = "polish" if not p["mcpServers"] else ("route" if p["mcpServers"][0]["args"] == ["mcp","--router"] else "command")
            if mcp is None: mcp = p["mcpServers"]
            assert mcp == p["mcpServers"]
            prefix = p["_meta"]["antigravity"]["systemPrompt"]["append"]
            assert prefix
            if role == "route" and "对话索引" in prefix or role == "polish" and "术语表" in prefix:
                with open("prefixes","a") as out: print(json.dumps([role,sid,prefix],ensure_ascii=False),file=out)
            sessions[sid] = dict(role=role, prefix=prefix, values=dict(model="gemini-4-neon", thought_level="high", mode="plan"))
            answer(i, sessionId=sid, configOptions=options(sid))
        elif method == "session/set_config_option":
            if p["configId"] == "thinking_style":
                assert p["value"] in ("low","medium")
                p["configId"] = "thought_level"
            elif p["configId"] == "model" and p["value"] == "gemini-4-hydrogen":
                sessions[sid]["values"]["thought_level"] = "medium"
            assert p["configId"] in sessions[sid]["values"]
            if p["configId"] == "model": sessions[sid]["bound"] = True
            sessions[sid]["values"][p["configId"]] = p["value"]
            answer(i, configOptions=options(sid))
        elif method == "session/prompt":
            role = sessions[sid]["role"]
            cfg = sessions[sid]["values"]
            assert cfg["mode"] == "default" and sessions[sid]["bound"]
            print("progress before a JSON frame", flush=True)
            text = p["prompt"][0]["text"]
            if text == "fail with stderr":
                print("x" * 24000 + " missing agent binary DB_PASSWORD=fake-private", file=sys.stderr)
                sys.exit(1)
            if text == "append detail":
                answer(prompts.pop(sid), stopReason="end_turn")
                chunk(sid, "appended")
                answer(i, stopReason="end_turn")
                continue
            prompts[sid] = i
            if text.endswith("start steer"):
                chunk(sid, "started ")
                continue
            if text.endswith("工具已取消"):
                challenge(sid, "run_command", dict(CommandLine="echo stopped"))
                for status in ("in_progress","cancelled"):
                    update(sid, "tool_call_update", toolCallId="op-"+sid, status=status)
                chunk(sid, "已取消工具")
                continue
            if text in ("暂缓回执", "回执前失败"): sessions[sid]["grant"] = text
            if text.endswith("连续审批"):
                for slot,cmd in enumerate(["git push origin feat/t3-approval\u200b-"+"remote/"*12+"preview --force-with-lease --delete",
                                           "bun run test --suite core"]):
                    op = sid+"-"+str(slot)
                    tool = dict(toolCallId=op, name="run_command", rawInput=dict(Cwd="/Projects/Meridian", CommandLine=cmd))
                    emit(id="batch-"+op,method="session/request_permission",params=dict(sessionId=sid,toolCall=tool,
                         options=[dict(optionId="no",kind="reject_once"),dict(optionId="yes",kind="allow_once")]))
                sessions[sid]["left"] = 2
                continue
            if text.endswith("投递失败"):
                sessions[sid]["exit"] = True
                challenge(sid, "run_command", dict(CommandLine="echo unavailable"))
                continue
            if role == "command" and text.endswith("recommend a task"):
                sessions[sid]["recommended"] = True
                chunk(sid, "查看上次任务。[[work:previous]]")
                challenge(sid, "run_command", dict(CommandLine="pwd"))
                continue
            if role == "command" and text.endswith("打开内存看板"):
                assert sessions[sid].pop("recommended")
                chunk(sid, "追问已收到。[[work:current]]")
                answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if role == "route" and "本地检索线索" in text:
                with open("turns","a") as out: print(json.dumps([sid,text],ensure_ascii=False),file=out)
            if role == "polish" and text.startswith("项目线索\n"):
                assert cfg["thought_level"] == "xhigh" and not p.get("mcpServers")
                if "模拟画像失败" in text:
                    emit(id=prompts.pop(sid), error=dict(code=-32603,message="连接失败，DB_PASSWORD=test-only，请重试"))
                    continue
                with open("profiles","a") as out:
                    print(json.dumps(text,ensure_ascii=False),file=out)
                chunk(sid, json.dumps(dict(product="仓储工作台", summary="现场盘点和异常复核",
                                            modules=["库位管理", "StockScanner"], boundary="仓库现场使用",
                                            keywords=["货架校准", "BinLocator"])))
                answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if role == "polish" and text.startswith("旧摘要\n"):
                assert cfg["model"] == "gemini-helium" and cfg["thought_level"] == "xhigh"
                prior, recent = text.split("\n新增问答\n")
                old = json.loads(prior.split("\n")[1])
                with open("summaries","a") as out:
                    print(json.dumps(json.loads(recent),ensure_ascii=False,sort_keys=True),file=out)
                if incomplete and "追加检查" in recent:
                    incomplete = False
                    chunk(sid, '{"current_focus":"缺少其余字段"}')
                    answer(prompts.pop(sid),stopReason="end_turn")
                    continue
                chunk(sid, json.dumps(dict(origin_anchor="其他" if old else "追踪进展",
                                            milestones=["完成复测" if old else "确认范围"],
                                            current_focus="已完成" if old else "排查中", keywords=["Scanner"])))
                answer(prompts.pop(sid),stopReason="end_turn")
                continue
            if role == "route" and text == "verify":
                sessions[sid]["checking"] = True
                challenge(sid, "call_mcp_tool", dict(ServerName="meridian", ToolName="meridian_search_rooms",
                                                      Arguments=dict(query="盘点")))
                continue
            if role == "route" and text == "parallel":
                import time
                chunk(sid, "still ")
                time.sleep(.1)
                chunk(sid, "alive")
                answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if role == "route" and len(p["prompt"]) == 1 and "改动测试" in text:
                with open("routes","a") as out: print(text.splitlines()[-1], file=out)
                item = dict(rank=1, client="antigravity", action="send", conversationId="c2", confidence=.96,
                            reason="指定了库存盘点", evidenceTier="explicit_target",intentRisk="read_or_discuss")
                other = dict(rank=2, client="antigravity", action="send", conversationId="c1", confidence=.21,
                             reason="主题相似",evidenceTier="weak_guess",intentRisk="normal_edit")
                chunk(sid, json.dumps(dict(candidates=[item,other], recommendedTitle="直接修改", recommendedExecutionMode="execute")))
                answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if role == "route" and text.endswith("匹配排班任务"):
                prefix = sessions[sid]["prefix"]
                options_json = json.loads(prefix.split("可用预设\n")[1].splitlines()[0])
                assert [option["id"] for option in options_json] == ["weekly"]
                assert options_json[0]["hint"] == "按周整理排班" and "可用预设" not in text
                assert "只在发送时追加" not in prefix + text
                if text.endswith("原音匹配排班任务"):
                    assert p["prompt"][1]["mimeType"] == "audio/mp4"
                items = [dict(rank=1,client="antigravity",action="send",conversationId="c2",topic="门店排班按周导出重构",
                              confidence=.97, evidenceTier="explicit_target", intentRisk="read_or_discuss"),
                         dict(rank=2,client="antigravity",action="new",projectId="p",confidence=.21,
                              topic="  排班汇总导出页面表头在紧凑模式下的留白  "),
                         dict(rank=3,client="antigravity",action="send",conversationId="c1",topic="跟进排班数据核对")]
                chunk(sid, json.dumps(dict(candidates=items, recommendedPresetId="weekly")))
                answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if role == "command" and text.endswith("same question"):
                if sessions[sid].pop("retry", False):
                    chunk(sid, "fresh")
                    answer(prompts.pop(sid), stopReason="end_turn")
                else:
                    stopped = sid
                    challenge(sid, "run_command", dict(CommandLine="first"))
                continue
            if "timeout" in text: continue
            if "invalid" in text:
                chunk(sid,"{}")
                answer(prompts.pop(sid),stopReason="end_turn")
                continue
            if role == "command" and text == "reject":
                sessions[sid]["role"] = "reject"
                challenge(sid, "run_command", dict(CommandLine="pwd"))
                continue
            if role == "command":
                challenge(sid, "call_mcp_tool", dict(ServerName="meridian", ToolName="meridian_codex_relay",
                          Arguments=dict(action="steer",message="确认测试")))
                continue
            assert cfg["thought_level"] == "low"
            assert cfg["model"] == ("gemini-4-hydrogen" if role=="route" else "gemini-helium")
            audio = p["prompt"][1]
            assert audio["type"] == "audio" and audio["mimeType"] == "audio/mp4"
            payload = base64.b64decode(audio["data"])
            if role == "polish" and payload == b"partial":
                chunk(sid,"只写了半句")
                answer(prompts.pop(sid),stopReason="max_tokens")
                continue
            assert payload[4:8] == b"ftyp"
            challenge(sid,"write_file",dict(TargetFile="test"))
        elif method is None:
            if str(i).startswith("batch-"):
                _,sid,slot = i.split("-")
                allowed=req["result"]["outcome"]["optionId"]=="yes"
                if not os.path.exists("continue"):
                    import time
                    until=time.monotonic()+35
                    while not os.path.exists("continue") and time.monotonic()<until: time.sleep(.02)
                update(sid,"tool_call_update",toolCallId=sid+"-"+slot,status="completed" if allowed else "failed")
                sessions[sid]["left"] -= 1
                if not sessions[sid]["left"]:
                    chunk(sid, "已处理两项权限请求。")
                    answer(prompts.pop(sid),stopReason="end_turn")
                continue
            sid = i[4:]
            if sessions[sid].get("exit"): sys.exit(1)
            grant = sessions[sid].pop("grant", None)
            if grant:
                assert req["result"]["outcome"]["optionId"] == "yes-"+sid
                if grant == "暂缓回执":
                    chunk(sid, "等待确认")
                else:
                    update(sid, "tool_call_update", toolCallId="op-"+sid, status="failed")
                    answer(prompts.pop(sid), stopReason="end_turn")
                continue
            if sid == stopped:
                assert req["result"]["outcome"] == {"outcome":"selected","optionId":"no-"+sid}
                if sessions[sid].get("denied"):
                    sessions[sid]["retry"] = True
                    answer(prompts.pop(sid), stopReason="cancelled")
                    stopped = None
                else:
                    sessions[sid]["denied"] = True
                continue
            role = sessions[sid]["role"]
            if sessions[sid].pop("checking", False):
                assert req["result"]["outcome"] == {"outcome":"selected","optionId":"yes-"+sid}
                import time
                time.sleep(.45)
                chunk(sid,"checked")
                answer(prompts.pop(sid),stopReason="end_turn")
                continue
            prefix = "yes-" if role == "command" else "no-"
            assert req["result"]["outcome"] == {"outcome":"selected","optionId":prefix+sid}
            update(sid,"tool_call_update",toolCallId="op-"+sid,status="in_progress")
            update(sid,"tool_call_update",toolCallId="op-"+sid,status="completed" if role=="command" else "failed")
            if role == "route":
                chunk(sid, json.dumps(dict(candidates=[
                    dict(rank=1,client="codex",action="send",conversationId="not-in-snapshot",folderPath="/untrusted"),
                    dict(rank=2,client="antigravity",action="send",conversationId="c2",folderPath="/untrusted")
                ], recommendedTitle="继续处理筛选条件", recommendedExecutionMode="plan")))
            elif role == "reject":
                sessions[sid]["role"] = "command"
            elif role == "polish":
                chunk(sid,"<think>internal</think>保留")
                chunk(sid,"对比。")
            else:
                chunk(sid,"ok")
            answer(prompts.pop(sid),stopReason="end_turn")
        elif method == "session/cancel":
            if sid == stopped:
                assert sessions[sid]["denied"]
                chunk(sid, "stale")
                challenge(sid, "run_command", dict(CommandLine="late"))
            elif sid in prompts:
                answer(prompts.pop(sid), stopReason="cancelled")
        elif method == "session/close":
            sessions.pop(sid)
            answer(i)
    """#
}
