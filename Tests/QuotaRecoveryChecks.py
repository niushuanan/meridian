#!/usr/bin/python3
"""Use the signed CLI in a temporary profile. Only desktop readiness and delivery are simulated."""
import json
import os
import subprocess
import sys
from pathlib import Path

THREAD = os.environ["RECOVERY_THREAD"]
NEW = "new-thread"
SENTINEL = "fixture-should-never-appear"


def accounts(*args):
    child = subprocess.run([os.environ["MERIDIAN_RELEASE_BINARY"], "accounts", *args],
                           capture_output=True, text=True, timeout=5)
    doc = json.loads(child.stdout)
    assert child.returncode == 0 and doc["ok"]
    return doc


def respond(args):
    mode = os.environ["RECOVERY_CASE"]
    official = mode == "official"
    if args[0] == "accounts":
        assert "--json" in args and os.environ["MERIDIAN_TEST_HOME"]
        if mode == "overloaded":
            assert args[1] == "check-limit"
        doc = accounts(*args[1:])
        if args[1] == "check-limit" and os.environ["RECOVERY_TURN"] == "done":
            check = doc["data"]
            assert check["thresholdReached"] and not check["limitExceeded"]
            assert check["effectiveThreshold"] in (15, 68) and check["triggerReason"] == "threshold_reached"
        if args[1] == "current":
            assert doc["data"]["mode"] == mode
            doc["data"]["desktopReady"] = os.environ["RECOVERY_TURN"] != "done"
        return doc
    assert os.environ["RECOVERY_TURN"] == THREAD, "Completed work must never be replayed"
    if args[0] == "read":
        assert not official and args[2] == THREAD and "--include-tools" not in args
        return {"cwd": str(Path.cwd()), "title": "验收账号台", "turns": [
            {"codex": "已测卡片\naccess_token=" + SENTINEL, "commands": ["do not include"]}]}
    assert args[args.index("--mode") + 1] == "execute"
    message = args[args.index("--message") + 1]
    assert SENTINEL not in message and "do not include" not in message
    if official:
        assert args[:3] == ["send", "--thread", THREAD] and "中断处继续" in message
    else:
        assert args[:3] == ["new", "--project", str(Path.cwd())]
        assert "已测卡片" in message and "核对表格" in message and "--no-wait" in args
    return {"ok": True, "thread_id": THREAD if official else NEW, "stdout": SENTINEL}


def run(script, mode, dry=False, turn=THREAD, default_relay=False):
    tool = str(Path(__file__).resolve())
    argv = [sys.executable, script, "--thread", turn, "--handoff-note", "核对表格", "--meridian-bin", tool]
    if not default_relay:
        argv += ["--relay-script", tool]
    proc = subprocess.run(argv + (["--dry-run"] if dry else []), capture_output=True,
                          text=True, env=dict(os.environ, RECOVERY_CASE=mode, RECOVERY_TURN=turn), timeout=15)
    assert SENTINEL not in proc.stdout + proc.stderr
    data = json.loads(proc.stdout)
    if mode == "overloaded":
        assert proc.returncode == 1 and data["code"] == "not_limited" and not data["switched"]
    elif dry:
        assert data["dryRun"] and not data["delivered"] and not data["switched"]
    elif turn == "done":
        assert proc.returncode == 0 and data["switched"] and not data["delivered"]
        assert data["action"] == "switch_only" and data["triggerReason"] == "threshold_reached"
        assert data["thresholdReached"] and data["effectiveThreshold"] == (15 if mode == "official" else 68)
        assert not data["limitExceeded"] and "newThreadID" not in data
    else:
        assert proc.returncode == 0 and data["delivered"] and data["kind"] == mode
        assert data["limitExceeded"] and data["triggerReason"] == "limit_exceeded"
        assert data["oldThreadID"] == THREAD and data["newThreadID"] == (THREAD if mode == "official" else NEW)
        assert data["action"] == ("send" if mode == "official" else "new")


if os.environ.get("RECOVERY_CASE"):
    print(json.dumps(respond(sys.argv[1:])))
else:
    run(sys.argv[1], "overloaded", turn="busy")
    active = accounts("current", "--json")["data"]["id"]
    run(sys.argv[1], "official", True, "done")
    run(sys.argv[1], "official", turn="done")
    accounts("switch", active, "--no-restart", "--json")
    run(sys.argv[1], "official", True)
    relay = Path(os.environ["MERIDIAN_TEST_HOME"]) / ".gemini/config/skills/codex-relay/scripts/codex_relay.py"
    relay.parent.mkdir(parents=True)
    relay.symlink_to(Path(__file__).resolve())
    run(sys.argv[1], "official", default_relay=True)
    accounts("policy", "--threshold", "68", "--json")
    run(sys.argv[1], "relay", turn="done")
    accounts("switch", "--restore-official", "--no-restart", "--json")
    run(sys.argv[1], "relay")
    print("PASS Quota recovery · desktop offline, default relay, original send, sanitized handoff, dry run, overload")
