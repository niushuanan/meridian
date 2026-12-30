# Keep quick checks and native captures inside the checkout that built the test binary.
osTemp="$(getconf DARWIN_USER_TEMP_DIR)"
scratch="$osTemp"
if (( fast )); then scratch="$project/.build"; fi
suite="$(mktemp -d "${scratch:A}/meridian-checks.XXXXXXXX")"
work="$suite/work"
mkdir -m 700 "$work"
trap 'cd "$project"; rmdir "$work" "$suite" 2>/dev/null || true' EXIT
cd "$work"
export TMPDIR="$suite/"
sandbox=(sandbox-exec -D "GIT=$project/.git" -D "USERHOME=$HOME" -D "ROOT=$suite" -D "ATOMIC=${osTemp:A}/TemporaryItems"
    -D "AUTH=$HOME/.codex/auth.json" -D "VAULT=$HOME/Library/Application Support/BigBrother/Accounts" -D "DSH=${MERIDIAN_DSH_DIR:-}" -p)
profile='
(version 1)
(allow default)
(deny file-read* (subpath (param "GIT")) (literal (param "AUTH")) (subpath (param "VAULT"))
    (literal (string-append (param "USERHOME") "/.codex/config.toml"))
    (subpath (string-append (param "USERHOME") "/.cc-switch")))
(deny process-exec (subpath "/Applications/Codex.app") (subpath "/Applications/ChatGPT.app") (subpath "/Applications/Antigravity.app")
    (subpath "/System/Applications/Utilities/Terminal.app"))
(deny file-write*)
(allow file-write* (subpath (param "ROOT")) (subpath (param "ATOMIC")) (literal "/dev/null"))
(deny network-outbound)
'
if [[ -n "${MERIDIAN_DSH_DIR:-}" ]]; then profile+='(deny file-read* file-write* (subpath (param "DSH")))'; fi
fixtures="$profile"'
(deny file-read* (subpath (string-append (param "USERHOME") "/.codex"))
    (subpath (string-append (param "USERHOME") "/.gemini"))
    (subpath (string-append (param "USERHOME") "/.dsh"))
    (subpath (string-append (param "USERHOME") "/Library/Application Support/BigBrother")))
'
# Ask the kernel about access rights without opening or statting any protected file.
$sandbox "$fixtures" /usr/bin/python3 -B - <<'PY'
import ctypes as c
import os
check = c.CDLL("/usr/lib/libsandbox.dylib").sandbox_check
check.argtypes = [c.c_int, c.c_char_p, c.c_int]
def access(operation, path):
    return check(os.getpid(), operation, 1, c.c_char_p(os.fsencode(path)))
if access(b"file-read-data", "/usr/bin/true") != 0 or access(b"file-write-data", os.getcwd()) != 0:
    raise SystemExit("Cannot verify the sandbox policy")
protected = [".codex/auth.json", ".codex/config.toml", ".codex/tokscale-token-report/locked-history.json",
             ".cc-switch/cc-switch.db", "Library/Application Support/BigBrother/Accounts/policy.json"]
dsh = os.environ.get("MERIDIAN_DSH_DIR")
if dsh: protected.append(os.path.join(dsh, ".git/HEAD"))
for item in protected:
    path = os.path.join(os.environ["HOME"], item)
    if any(access(op, path) != 1 for op in (b"file-read-data", b"file-write-data", b"file-write-unlink")):
        raise SystemExit("Protected path is accessible: " + item)
for file in ("history.bin", "index.bin", "usage.log"):
    path = os.environ["HOME"] + "/Library/Application Support/BigBrother/" + file
    if any(access(op, path) != 1 for op in (b"file-write-data", b"file-write-unlink")):
        raise SystemExit("Real ledger is writable")
print("PASS Isolation · kernel denies reads, writes and deletion for Codex, provider DB and vault")
if dsh: print("PASS Isolation · DSH checkout reads, writes and deletion denied")
print("PASS Isolation · real ledger writes and deletion denied")
PY
