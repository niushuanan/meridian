#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

fail() { print -u2 -- "$1"; exit 1; }
[[ -d .git && "$(git branch --show-current)" == main ]] ||
    fail '只能在主仓 main 装机。请在任务工作区完成构建和测试。'
[[ $# == 0 || ( $# == 1 && "$1" == --launch ) ]] || fail '用法：zsh -f Packaging/install-cli.zsh [--launch]'

sourceApp="$PWD/dist/Meridian.app"
[[ -d "$sourceApp" ]] || fail '请先构建 Meridian 应用。'
codesign --verify --strict --deep "$sourceApp"
info="$sourceApp/Contents/Info.plist"
cmp -s Packaging/App.plist "$info" || fail '应用信息与主仓不一致，请重新构建后再装机。'
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
bundleID="$(plutil -extract CFBundleIdentifier raw "$info")"
[[ "$version" =~ '^[0-9]+([.][0-9]+)*$' ]] || fail '请检查应用版本号。'

apps="$HOME/Applications"
app="$apps/Meridian $version/Meridian.app"
link="$HOME/.local/bin/meridian"
[[ ! -e "$link" || -L "$link" ]] || fail '命令位置已有独立文件，未覆盖。'
[[ ! -L "${app:h}" && ! -L "$app" ]] || fail '装机目录不能是软链。'
installed=()
for other in "$apps"/Meridian\ [0-9]*/Meridian.app(N/) "$apps"/Meridian.app(N/); do
    [[ "${other:h}" == "$apps" || "${other:h:t}" =~ '^Meridian [0-9]+([.][0-9]+)*$' ]] || continue
    [[ ! -L "${other:h}" && -f "$other/Contents/Info.plist" ]] || continue
    if [[ "$(plutil -extract CFBundleIdentifier raw "$other/Contents/Info.plist")" == "$bundleID" ]]; then
        installed+=("$other")
    fi
done
[[ ! -e "$app" || ${installed[(Ie)$app]} != 0 ]] || fail '装机位置已有其他内容，未覆盖。'

# 同卷交换后，原件留在暂存区。失败时反向执行即可恢复。
replaceEntry() {
    if [[ ! -e "$2" && ! -L "$2" ]]; then
        mv -h "$1" "$2"
        return
    fi
    swift - "$1" "$2" <<'SWIFT'
import Darwin
let paths = CommandLine.arguments
if renamex_np(paths[1], paths[2], UInt32(RENAME_SWAP)) != 0 {
    perror("无法交换安装文件")
    exit(1)
}
SWIFT
}

mkdir -p "$apps" "${link:h}"
stage="$(mktemp -d "$apps/.meridian-install.XXXXXXXX")"
restoreApp=0 restoreLink=0 created=0
reopen=""
cleanup() {
    if (( restoreLink )); then replaceEntry "$link" "$stage/meridian"; fi
    if (( restoreApp )); then replaceEntry "$app" "$stage/Meridian.app"; fi
    if (( created )); then rmdir "${app:h}"; fi
    find "$stage" -delete
    if [[ -n "$reopen" ]]; then open "$reopen" || fail "启动失败，请手动打开 $reopen"; fi
}
trap cleanup EXIT
ditto "$sourceApp" "$stage/Meridian.app"
codesign --verify --strict --deep "$stage/Meridian.app"
cli=Contents/Helpers/meridian
if [[ ! -x "$stage/Meridian.app/$cli" ]]; then cli=Contents/MacOS/meridian; fi
[[ -x "$stage/Meridian.app/$cli" && ! "$stage/Meridian.app/$cli" -ef "$stage/Meridian.app/Contents/MacOS/Meridian" ]] ||
    fail '应用包内缺少独立的 meridian 命令。'
ln -s "$app/$cli" "$stage/meridian"

# 只向正式装机和旧软链曾使用的主仓构建包请求正常退出。
reopen="$(swift - "$bundleID" "$sourceApp" "${installed[@]}" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let running = NSRunningApplication.runningApplications(withBundleIdentifier: args[1]).filter {
    guard $0.executableURL?.lastPathComponent == "Meridian", let path = $0.bundleURL?.path else { return false }
    return args.dropFirst(2).contains(path)
}
let previous = running.first?.bundleURL?.path
for app in running { app.terminate() }
let deadline = Date().addingTimeInterval(10)
while running.contains(where: { !$0.isTerminated }) {
    if Date() >= deadline {
        FileHandle.standardError.write(Data("Meridian 仍在运行，请退出后重试。\n".utf8))
        exit(1)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
if let previous { print(previous) }
SWIFT
)"
if [[ ! -d "${app:h}" ]]; then mkdir "${app:h}"; created=1; fi
replaceEntry "$stage/Meridian.app" "$app"
restoreApp=1
codesign --verify --strict --deep "$app"
replaceEntry "$stage/meridian" "$link"
restoreLink=1
reported="$("$link" --version)"
[[ "$reported" == "meridian $version" ]] || fail '命令版本与安装包不一致。'
print "$reported"
"$link" config init --json > /dev/null
"$link" skill install --target all --json
"$link" skill check --target all --json

restoreLink=0 restoreApp=0 created=0
if [[ -n "$reopen" || "${1:-}" == --launch ]]; then reopen="$app"; fi
for other in "${installed[@]}"; do
    [[ "$other" != "$app" ]] || continue
    find "$other" -delete
    folder="${other:h}"
    if [[ "$folder" != "$apps" ]]; then
        if [[ -f "$folder/.DS_Store" ]]; then unlink "$folder/.DS_Store"; fi
        contents=("$folder"/*(DN))
        if (( ! $#contents )); then rmdir "$folder"; fi
    fi
done
trap - EXIT
cleanup
print "已安装 $app"
