import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func managedFixture(_ root: URL) throws -> CollaborationRunner {
        for name in ["agy", "codex"] { _ = try Self.fixtureProgram(name, Self.managedProgram, at: root) }
        return try setupRunner(root)
    }

    private static let managedProgram = #"""
    #!/usr/bin/python3 -B
    import sys, json, subprocess, uuid, pathlib, time
    root = pathlib.Path(__file__).parents[2]
    acp = sys.argv[1] == "acp"
    assert acp or sys.argv[1:] == ["app-server"]
    def log(text):
        with (root/"events").open("a") as f: print(text, file=f)
    def send(**msg):
        print(json.dumps(msg), flush=True)
    def answer(**fields):
        send(id=i,result=fields)
    def call(name, **args):
        env = server["env"]
        if acp: env = {field["name"]:field["value"] for field in env}
        assert env["MERIDIAN_CONTEXT"] == "collaboration"
        env = dict(env, MERIDIAN_TEST_HOME=str(root), HOME=str(root), TMPDIR=str(root)+"/", PATH="/usr/bin:/bin")
        data = json.dumps({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"meridian_"+name,"arguments":args}})+"\n"
        reply = subprocess.run([server["command"],*server["args"]],env=env,input=data,text=True,
                               capture_output=True,timeout=10,check=True).stdout
        assert len(reply.encode()) < 8000
        result = json.loads(reply)["result"]
        assert not result.get("isError"), result
        return result["structuredContent"]
    def submit(verdict="pass", **args):
        reply = call("submit_result",verdict=verdict,deliverables=["清单"],**args)
        assert reply["accepted"]
    def finish(text):
        if acp:
            send(method="session/update",params=dict(sessionId=sid,update=dict(sessionUpdate="agent_message_chunk",
                 content=dict(type="text",text=text))))
            answer(stopReason="end_turn")
        else:
            send(method="item/agentMessage/delta",params=dict(threadId=sid,turnId=turn,delta=text))
            send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="completed")))
            answer(turn=dict(id=turn))

    approving = False
    holds_lock = False
    for row in sys.stdin:
        frame=json.loads(row)
        method,p,i=frame.get("method"),frame.get("params",{}),frame.get("id")
        if method == "initialize":
            if acp: answer(protocolVersion=1)
            else: answer(userAgent="isolated")
        elif method in ["session/new","session/resume"]:
            sid=p.get("sessionId",str(uuid.uuid4()))
            server=p["mcpServers"][0]
            log(method+" "+sid)
            answer(sessionId=sid,configOptions=[dict(id="mode",currentValue="default")])
        elif method == "session/close":
            answer()
        elif method == "session/prompt":
            text = p["prompt"][0]["text"]
            if "并行核算" in text:
                children = [call("delegate",key=label,agentId="codex",instruction="核算明细"+label)["id"]
                            for label in ["A","B"]]
                finish("等明细")
            elif "子任务已结束" in text:
                assert all(text.count(child)==1 for child in children)
                assert "明细B" in text
                if (root/"fail").exists():
                    assert children[0]+" · failed" in text
                    failed=call("run_status",id=children[0])
                    assert failed["status"]=="failed" and "无法读取明细A" in failed["note"]
                    submit(summary="A 读取失败，B 已核对")
                else:
                    assert "/\u2060publish 仅供参考" in text
                    submit(summary="两份明细均已核对")
                log("wake "+sid)
                finish("已合并")
            elif "等待宿主退出" in text:
                submit(summary="原会话已交付")
                log("submitted "+sid)
            elif "核实后新开" in text:
                log("restart "+sid)
                submit(summary="新会话执行一次")
                finish("完成")
            elif "不要重做" in text and not approving:
                log("correct "+sid)
                submit(summary="初次成果")
                finish("已补交")
            elif "复核金额" in text:
                assert "/\u2060review" in text and "核对附件" in text
                assert "初次成果" not in text and "原始需求" not in text
                assert text.count("金额有误")==1
                log("redo "+sid)
                submit(summary="修订")
                finish("已修订")
            elif "测试审批" in text or approving:
                command=dict(toolCallId="ask",name="run_command",rawInput=dict(CommandLine="echo 1"))
                prompt=i
                send(id="approval",method="session/request_permission",params=dict(sessionId=sid,toolCall=command,
                    options=[dict(kind="allow_once",optionId="yes"),dict(kind="reject_once",optionId="no")]))
            else:
                assert "调整订单" in text and "核对订单" not in text
                log("make "+sid)
                result=call("delegate",key="order",agentId="codex",instruction="校对总计",mode="wait",timeoutMs=6000)
                assert result["result"]["summary"]=="合计正确",result
                finish("未提交")
        elif i == "approval":
            assert frame["result"]["outcome"]["optionId"]=="yes"
            log("approved")
            i=prompt
            if approving: submit(summary="完成审批")
            approving=True
            finish("完成")
        elif method in ("thread/start", "thread/resume"):
            assert p["sandbox"]==("workspace-write" if p["approvalPolicy"]=="on-request" else "read-only")
            if method == "thread/resume":
                if (root/"writer").exists():
                    send(id=i,error=dict(code=-32600,message="thread already has an active writer"))
                    continue
                sid=p["threadId"]
                assert p["config"]["model_reasoning_effort"]=="medium"
            else: sid=str(uuid.uuid4())
            server=p["config"]["mcp_servers.meridian"]
            answer(thread=dict(id=sid))
        elif method == "turn/start":
            turn=str(uuid.uuid4())
            send(method="turn/started",params=dict(threadId=sid,turn=dict(id=turn)))
            text=p["input"][0]["text"]
            if "权限回传" in text:
                send(method="item/started",params=dict(threadId=sid,turnId=turn,
                     item=dict(type="commandExecution",id="op",command="echo codex",cwd=str(root))))
                send(id=72,method="item/commandExecution/requestApproval",
                     params=dict(threadId=sid,turnId=turn,itemId="op"))
                answer(turn=dict(id=turn))
            elif "补发验收要求" in text:
                assert sid=="original-writer"
                submit(summary="按补发指令验收")
                finish("完成核对")
            elif "独立检查补充要求" in text:
                assert "等待引导晚到" in text and "晚到消息已处理" in text
                assert text.count("补充晚到")==1, text
                assert all(s not in text for s in ("内部工具日志","开发过程","上次交接","未送达的要求"))
                submit(summary="已按补充要求独立核验")
                finish("已完成核验")
            elif "等待子任务期间" in text:
                call("delegate",key="line",agentId="codex",instruction="核算明细C")
                finish("等待子任务")
            elif "子任务已结束" in text:
                log("resumed "+sid)
                answer(turn=dict(id=turn))
            elif "等待引导" in text:
                if "晚到" in text:
                    send(method="item/completed",params=dict(threadId=sid,turnId=turn,item=dict(
                         type="commandExecution",id="tool",command="ls",aggregatedOutput="内部工具日志")))
                    send(method="item/agentMessage/delta",params=dict(threadId=sid,turnId=turn,delta="开发过程"))
                    submit(summary="追加前的结论")
                log("steer-"+text.splitlines()[0]+" "+sid)
                answer(turn=dict(id=turn))
            elif "补充晚到" in text:
                assert p["clientUserMessageId"]==message and p["input"]==extra
                if "补交" not in text:
                    submit(summary="晚到消息已处理")
                    submit(summary="晚到消息已处理")
                finish("下一轮补充")
            elif "不要重做" in text:
                submit(summary="晚到补交消息已处理")
                finish("已按补充要求提交")
            elif "同端接力" in text:
                (root/"writer").touch()
                holds_lock=True
                log("first "+sid)
                submit(summary="已读订单")
                finish("第一步结束")
            elif "核对接力" in text:
                assert method=="turn/start" and "已读订单" in text
                log("second "+sid)
                submit(summary="同一会话继续")
                finish("第二步结束")
            elif "核算明细" in text:
                label = text.splitlines()[0][-1]
                (root/label).touch()
                until = time.monotonic()+6
                if label=="A" and (root/"fail").exists():
                    while not (root/"B").exists() and time.monotonic()<until: time.sleep(.02)
                    submit(summary="未确认的旧结果")
                    send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="failed",
                         error=dict(message="无法读取明细A"))))
                    answer(turn=dict(id=turn))
                    continue
                while not (root/"release").exists() and time.monotonic()<until: time.sleep(.02)
                assert (root/"release").exists()
                submit(summary="/publish 仅供参考" if label=="A" else "明细B")
                finish("明细已核对")
            elif "等待中断" in text:
                log("waiting")
                answer(turn=dict(id=turn))
            elif "校对总计" in text:
                assert "调整订单" not in text and "原始需求" not in text
                log("child "+sid)
                submit(summary="合计正确")
                finish("只读检查结束")
            else:
                assert "核对订单" in text and "上次交接" not in text
                log("review "+sid)
                if "初次成果" in text:
                    send(method="item/completed",params=dict(threadId=sid,turnId=turn,item=dict(
                         type="commandExecution",id="log",command="ls",aggregatedOutput="核对附件")))
                    submit("reject",summary="金额有误",rejectionReason="/review 复核金额")
                    finish("退回")
                else:
                    assert "修订" in text
                    submit(summary="复审通过")
                    finish("通过")
        elif i == 72 and not method:
            assert frame["result"]["decision"]=="decline"
            send(method="serverRequest/resolved",params=dict(threadId=sid,turnId=turn,requestId=72))
            submit(summary="已停止写入")
            send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="completed")))
        elif method == "turn/steer":
            assert p["threadId"]==sid and p["expectedTurnId"]==turn
            extra=p["input"]
            message=p["clientUserMessageId"]
            assert extra[1]["type"]=="localImage" and extra[1]["path"].endswith("proof.png")
            assert pathlib.Path(extra[1]["path"]).read_bytes()==bytes([1])
            if "等待时追加" in extra[0]["text"]:
                assert "子任务已结束" in text
                submit(summary="已按追加要求合并")
                answer(turnId=turn)
                send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="completed")))
            elif "晚到" in extra[0]["text"]:
                send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="completed")))
                send(id=i,error=dict(code=-32600,message="no active turn"))
            else:
                assert extra[0]["text"]=="补充当轮"
                submit(summary="当轮消息已处理")
                answer(turnId=turn)
                send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="completed")))
        elif method == "turn/interrupt":
            log("stopped")
            send(method="turn/completed",params=dict(threadId=sid,turn=dict(id=turn,status="interrupted")))
            answer()
    if holds_lock:
        time.sleep(.4)
        (root/"writer").unlink()
    """#
}
