#!/usr/bin/env python3
"""Switch at a quota threshold. Resume only a turn that failed due to quota."""
import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

PRIVATE = re.compile(
    r"(?i)access_token|refresh_token|id_token|api[_-]?key|experimental_bearer_token|"
    r"bearer\s|authorization|password|secret|密钥|令牌|密码|(?:sk-|pt-|eyJ)[\w.-]{8,}|"
    r"[a-z0-9_./+=-]{40,}|://\S+\?|[^\s@]+@[^\s@]+"
)
IDENTIFIER = re.compile(r"[A-Za-z0-9_-]{1,80}")


class Stop(Exception):
    pass


def call(argv, timeout=45):
    try:
        proc = subprocess.run(argv + ["--json"], capture_output=True, text=True,
                              stdin=subprocess.DEVNULL, timeout=timeout)
        obj = json.loads(proc.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        raise Stop("command_unavailable") from None
    if not isinstance(obj, dict):
        raise Stop("invalid_result")
    if proc.returncode or obj.get("ok") is False:
        error = obj.get("error")
        code = error.get("code") if isinstance(error, dict) else obj.get("code")
        allowed = ("policy_disabled", "no_available_quota", "client_busy", "not_limited",
                   "reopen_failed", "MODEL_MISMATCH", "THREAD_BUSY", "MODEL_PREFLIGHT_FAILED")
        raise Stop(code if code in allowed else "command_failed")
    return obj.get("data", obj)


def clean(text, limit):
    lines = str(text or "").splitlines()
    return " ".join(s.strip() for s in lines if not PRIVATE.search(s) and not s.startswith("```"))[:limit]


def handoff(history, note):
    turns = history.get("turns") or []
    title = clean(history.get("title"), 100)
    progress = [clean(row.get("codex"), 180) for row in turns if isinstance(row, dict)]
    parts = [title, *[line for line in progress if line][-2:], clean(note, 280)]
    summary = "\n".join(s for s in parts if s)
    if not summary:
        raise Stop("handoff_note_required")
    return ("衔接原任务，以下仅为进展摘要。\n" + summary +
            "\n请先核对工作区和已完成步骤，从中断处继续。遵守原有授权与停止点，不重复发布或发送。")


def recover(args, result):
    thread = args.thread
    if not IDENTIFIER.fullmatch(thread) or PRIVATE.search(thread):
        raise Stop("invalid_thread")
    result["oldThreadID"] = thread
    cli = [args.meridian_bin, "accounts"]
    check = call(cli + ["check-limit", "--thread", thread])
    limited = check.get("limitExceeded") is True
    completed = check.get("status") == "completed"
    if not limited and not (completed and (check.get("thresholdReached") is True or
                                           (not args.dry_run and check.get("needsQuotaCheck") is True))):
        raise Stop("not_limited")
    cmd = cli + ["auto-switch", "--thread", thread]
    plan = call(cmd + (["--dry-run"] if args.dry_run else []), timeout=240)
    same = plan.get("canResumeSameThread")
    kind = plan.get("kind")
    if not isinstance(same, bool) or kind != ("official" if same else "relay"):
        raise Stop("invalid_plan")
    # The switching process rechecks the turn. Never replay a completed task.
    limited = plan.get("limitExceeded", limited) is True
    result.update(kind=kind, switched=plan.get("switched") is True, dryRun=args.dry_run,
                  limitExceeded=limited, triggerReason=plan.get("triggerReason", "limit_exceeded"),
                  thresholdReached=plan.get("thresholdReached") is True,
                  effectiveThreshold=plan.get("effectiveThreshold", 0))
    if isinstance(plan.get("resumedThreads"), list):
        result["resumedThreads"] = plan["resumedThreads"]
    if isinstance(plan.get("failedThreads"), list):
        result["failedThreads"] = plan["failedThreads"]
    if args.dry_run:
        return
    if not result["switched"]:
        raise Stop("not_switched")

    deadline = time.monotonic() + 30
    while True:
        current = call(cli + ["current"])
        if not limited or current.get("desktopReady") is True:
            break
        if time.monotonic() >= deadline:
            raise Stop("desktop_not_ready")
        time.sleep(0.5)
    if current.get("mode") != kind or current.get("id") != plan.get("target"):
        raise Stop("account_changed")
    if not limited:
        result.update(action="switch_only")
        return
    script = Path(__file__).with_name("codex_relay.py")
    if not script.is_file():
        script = Path.home() / ".gemini/config/skills/codex-relay/scripts/codex_relay.py"
    relay = [sys.executable, args.relay_script or str(script)]
    if same:
        message = "已自动切换至可用官方账号，请从中断处继续完成当前任务。"
        action = ["send", "--thread", thread, "--message", message, "--when-busy", "fail"]
    else:
        history = call(relay + ["read", "--thread", thread, "--turns", "3", "--max-chars", "600"])
        cwd = args.cwd or history.get("cwd")
        if not cwd or not Path(cwd).is_dir():
            raise Stop("project_required")
        action = ["new", "--project", cwd, "--message", handoff(history, args.handoff_note),
                  "--no-wait", "--method", "app-server"]
    sent = call(relay + action + ["--mode", "execute", "--quiet-heartbeat"], timeout=3720)
    target = sent.get("thread_id")
    if not isinstance(target, str) or not IDENTIFIER.fullmatch(target) or PRIVATE.search(target):
        raise Stop("unconfirmed_thread")
    if same != (target == thread):
        raise Stop("unexpected_thread")
    result.update(newThreadID=target, action=action[0], delivered=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--thread", required=True)
    p.add_argument("--cwd")
    p.add_argument("--handoff-note")
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--relay-script")
    p.add_argument("--meridian-bin", default=str(Path.home() / ".local/bin/meridian"))
    args = p.parse_args()
    result = {"ok": False, "delivered": False, "switched": False}
    try:
        recover(args, result)
        result["ok"] = True
    except Stop as exc:
        result["code"] = str(exc)
        if str(exc) == "reopen_failed":
            result["switched"] = True
    except (KeyError, TypeError, AttributeError, ValueError, OSError):
        result["code"] = "invalid_result"
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
