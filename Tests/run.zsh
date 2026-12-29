#!/bin/zsh
set -euo pipefail
if [[ -n "${MERIDIAN_DSH_DIR:-}" ]]; then export MERIDIAN_DSH_DIR="${MERIDIAN_DSH_DIR:A}"; fi
cd "${0:A:h:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

headerTest=${@[(I)--chrome]}
fast=$(( ${@[(I)--fast]} || headerTest ))
if (( fast && $# > 1 )); then print -u2 '请单独使用 --fast 或 --chrome。'; exit 1; fi
sources=(Package.swift {Sources,Tests,Packaging}/**/*.(swift|py|zsh|mjs)(N))
sources=(${sources:#Tests/run.zsh})
retiredGlyph='[s]parkles|'; retiredGlyph+=$'\u2726'
if /usr/bin/grep -nE "$retiredGlyph" $sources Tests/run.zsh Packaging/Skills/*/SKILL.md ||
   /usr/bin/grep -nE '(^|[[:space:]])([r]g|[r]m[[:space:]]+-rf)([[:space:]]|$)' $sources Tests/run.zsh; then exit 1; fi
if /usr/bin/grep -inE '(^|[^[:alnum:]_])([H]ashable|[H]asher|[h]ashValue|[h]ash|[C]ryptoKit|[C]ommonCrypto|[s]ha[-_0-9]*|[s]hasum|md5(sum)?|crc[0-9]*|fnv[[:alnum:]]*|djb2)([^[:alnum:]_]|$)' $sources ||
   /usr/bin/grep -nE '%[hH]' $sources ||
   /usr/bin/grep -nE '(^|[^[:alnum:]_])Set[[:space:]]*[(<]' $sources ||
   /usr/bin/grep -inE 'outliers?|异常[日]|小庄工作[台]|Super[A]gent|(^|[^[:alnum:]_.])[d]ocker([-_]compose)?([^[:alnum:]_.]|$)' $sources Packaging/App.plist ||
   /usr/bin/grep -nF '添加新账号（官方' Sources/Dashboard/Accounts/*.swift ||
   /usr/bin/grep -nE '深度分析|analysisOpen' Sources/Dashboard/Token/*.swift ||
   /usr/bin/grep -nF 'LazyVGrid' Sources/Dashboard/Accounts/*.swift ||
   /usr/bin/grep -nE '^import (Charts|SwiftUI)' Sources/MeridianCLI/*.swift ||
   /usr/bin/grep -nE '\.package[[:space:]]*\(|\.binaryTarget[[:space:]]*\(' Package.swift ||
   /usr/bin/grep -lE '(sk-|pt-|gh[pousr]_)[[:alnum:]_-]{24,}|BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY' $sources; then
    print -u2 '源码红线检查未通过'
    exit 1
fi
/usr/bin/awk 'FNR > 350 { print FILENAME " exceeds 350 lines"; exit 1 }' $sources Tests/run.zsh
/usr/bin/awk 'FNR > 250 { print FILENAME " exceeds 250 lines"; exit 1 }' Sources/WorkbenchCore/Digest/*.swift Sources/Dashboard/Pipeline/Digest*.swift
/usr/bin/awk 'FNR > 220 { print FILENAME " exceeds 220 lines"; exit 1 }' Sources/MeridianCLI/*.swift Sources/WorkbenchCore/Accounts/AutoSwitcher.swift
/usr/bin/awk 'FNR > 180 { print FILENAME " exceeds 180 lines"; exit 1 }' Sources/WorkbenchCore/Accounts/{TomlPatcher,RelayCatalog}.swift
(( $(wc -l < Sources/WorkbenchCore/Accounts/SwitchSettings.swift) <= 100 ))
(( $(wc -l < Sources/Dashboard/Token/ChartScrub.swift) <= 80 ))
skill=Packaging/Skills/meridian/SKILL.md
switchRef=Packaging/Skills/meridian/references/account-switching.md
boardRef=Packaging/Skills/meridian/references/monitor-board.md
templates=(Packaging/Skills/**/SKILL.md)
(( $#templates == 1 && $(wc -l < "$skill") <= 35 && $(wc -l < Packaging/Skills/AGENTS_SNIPPET.md) <= 3 )) && [[ -f "$switchRef" && -f "$boardRef" ]]
for rule in 'meridian work update' 'data.id' '--id' '--stage' '8–22' '--state needs_you' '--state working' '用户本人' '--ask' 'meridian work done' '--media' 'meridian token' 'accounts policy' 'meridian memory' 'references/account-switching.md' 'references/monitor-board.md'; do /usr/bin/grep -qF -- "$rule" "$skill"; done
for rule in 'meridian accounts policy' 'meridian accounts list' 'meridian accounts refresh' 'meridian accounts switch' 'lastSwitch' 'alreadyActive'; do /usr/bin/grep -qF -- "$rule" "$switchRef"; done
for rule in 'meridian board memories' 'meridian board add' '--origin' 'meridian board run-finish'; do /usr/bin/grep -qF -- "$rule" "$boardRef"; done
if /usr/bin/grep -nE 'meridian_quota_recover\.py|accounts auto-switch' "$skill" "$switchRef"; then exit 1; fi
(( $(wc -l < Sources/Resident/ResidentApp.swift) <= 330 ))
(( $(wc -l < Sources/Dashboard/Token/ForecastChart.swift) <= 180 ))
if /usr/bin/grep -nE 'Digest|SwiftUI|Charts' Sources/{Resident,MenuPanel}/*.swift; then exit 1; fi
/usr/bin/grep -qF 'application.setActivationPolicy(.accessory)' Sources/Dashboard/main.swift
/usr/bin/awk 'FNR > 260 { print FILENAME " exceeds 260 lines"; exit 1 }' Sources/WorkbenchCore/Pipeline/*.swift Sources/Instrument/Factory/*.swift
print "PASS Source · $(( $#sources + 1 )) files · line limit, direct comparisons, retired analysis removed"
design=Sources/Dashboard/Design
removed=(Appearance WorkbenchControls Token/AnalysisControls Token/RankingDetail Token/Breakdown)
for file in $removed; do
    [[ ! -e Sources/Dashboard/$file.swift ]] || { print -u2 "旧组件回流 $file"; exit 1; }
done
for rule in NavIcons:100 Theme:150 Controls:170 Segments:100 SelectMenu:160 DataPrimitives:230 SectionFold:120; do
    file="$design/${rule%:*}.swift"
    [[ -f "$file" ]] && (( $(wc -l < "$file") <= ${rule##*:} )) || { print -u2 "设计原语缺失或超行 $rule"; exit 1; }
done
for item in NavIcon Hairline StatsStrip StackedBarChart AlignedBarRow QuotaBar SectionFold TracklessSeg InsetSeg ActionButton ToggleSwitch SelectMenu TwoToneHeadline; do
    /usr/bin/grep -qF "struct $item" "$design"/*.swift || { print -u2 "缺少 $item"; exit 1; }
done
surfaces=(Sources/Dashboard/**/*.swift Sources/MenuPanel/*.swift Sources/Resident/*.swift)
warm='F9F8F5|F7F6F2|F6F2EC|F2F1ED|F1F0EC|E8E6E0|ECEAE4|FEF5E7|FDF8EC|FAF4EE|FDF6E9|F6F5F1|F2F1EE|E6E4DD|E3E1DA|EEEDE8|57534E|8C877E|A8A29E|B85636|161614|181816'
warm+='|A16A13|A56844|6E6A63|E6AD56|E49B57|82AA6A'
warm+='|F0F5FF|DFE7FF|B4C6FC|6E8EF7|2F54EB|3B82F6|F8F9FB'
retired='linen|sand|amberWash|AmountBar|WorkbenchSegmentedControl|StateTag|UnderlineTabs|AnalysisPicker|WorkbenchSwitch'
# The original Limix artwork contains its own blue gradient. It is never a control color.
chrome=(${surfaces:#Sources/MenuPanel/BrandLogos.swift})
if /usr/bin/grep -inE '(0x|#)2563EB|\.tint\(\.blue\)|\.accentColor\(\.blue\)' $chrome ||
   /usr/bin/grep -nE '●|○|•|size *\* *scale|pointSize *-' Sources/MenuPanel/*.swift ||
   /usr/bin/grep -nE '\.minimumScaleFactor' Sources/Dashboard/Pipeline/*.swift ||
   /usr/bin/grep -nE '•|\.overlay\(alignment: \.leading' Sources/Dashboard/**/*.swift ||
   /usr/bin/grep -nE '\.minimumScaleFactor|\.truncationMode' Sources/Dashboard/Token/*.swift "$design/DataPrimitives.swift" ||
   /usr/bin/grep -nE '\.shadow\(|\.opacity\(0\.08\)|\.allowsHitTesting\(lane' Sources/Dashboard/Pipeline/PipelineView.swift; then
    print -u2 "旧选态、状态标记、遮罩或动态缩字回流"
    exit 1
fi
if /usr/bin/grep -inE "(0x|#)($warm)|(^|[^[:alnum:]_])($retired)([^[:alnum:]_]|$)" $surfaces ||
   /usr/bin/grep -nE '(\.|func[[:space:]]+)(pill|box|rail|dot)[[:space:]]*\(|\.card\(|(^|[^[:alnum:]_])Dot([^[:alnum:]_]|$)|●|○|Circle[[:space:]]*\(|PointMark[[:space:]]*\(' $surfaces ||
   /usr/bin/grep -nF '.byTruncatingTail' ${surfaces:#Sources/MenuPanel/PanelDrawing.swift} ||
   /usr/bin/grep -nE '\.overlay\([[:space:]]*alignment:[[:space:]]*\.leading|\.byTruncating(Middle|Head)|Divider[[:space:]]*\(|NSFrameRect|\.frame\(width: [1-4](\.0)?[,)]' $surfaces ||
   /usr/bin/grep -inE '\.(stroke|border\(|shadow\(|setStroke).*(signal|blue|2F54EB|3B82F6|2563EB)|focusRingType[[:space:]]*=[[:space:]]*\.(default|exterior)' $surfaces ||
   /usr/bin/grep -nE '(lineWidth:|borderWidth[[:space:]]*=|\.border\(.+width:|setLineWidth\()[[:space:]]*([2-9]|[1-9][0-9])' $surfaces | /usr/bin/grep -vF '.lineStyle(' ||
   /usr/bin/grep -nE '…|"[^"]*\.\.\.[^"]*"|\.truncationMode\(' Sources/MenuPanel/*.swift ||
   /usr/bin/grep -nF '•' Sources/Dashboard/Pipeline/*.swift ||
   /usr/bin/grep -nE '^import (SwiftUI|Charts|MetalKit|WidgetKit)' Sources/MenuPanel/*.swift Sources/Resident/*.swift; then
    print -u2 'Meridian 视觉门禁未通过'
    exit 1
fi
for field in "$design/Controls" "$design/Segments" "$design/SelectMenu" Sources/Dashboard/WorkbenchTextField; do
    /usr/bin/grep -qF '.focusEffectDisabled()' "$field.swift"
done
/usr/bin/grep -qF 'focusRingType = .none' Sources/Dashboard/WorkbenchTextField.swift
/usr/bin/grep -qF '.frame(width: Theme.sidebarWidth)' Sources/Dashboard/WorkspaceView.swift
/usr/bin/grep -qF '.frame(width: Theme.inspectorWidth)' Sources/Dashboard/Pipeline/PipelineView.swift
factory=Sources/Dashboard/Pipeline
for item in WorkTimeline StageKanban RelayTrack BroadcastFeed FactoryOverview DecisionDrawer ConversationButtons LaunchToast WorkMeter; do
    /usr/bin/grep -qF "struct $item" "$factory"/*.swift
done
if /usr/bin/grep -inE 'board\.json|rollout-|kqueue|calibration|meridian_lane_|meridian_timeline_|本地整理|重新核查|DSH 深度|实时任务|\.shadow\(' \
   "$factory"/*.swift Sources/Instrument/Factory/*.swift Sources/WorkbenchCore/Pipeline/*.swift Sources/MeridianCLI/*.swift Packaging/Skills/*/SKILL.md; then exit 1; fi
/usr/bin/grep -qF 'static let headerHeight: CGFloat = 44' "$design/Theme.swift"
/usr/bin/grep -qF '.frame(height: Theme.headerHeight)' "$design/PageHeader.swift"
for file in Sources/Dashboard/{Token/TokenMonitor,Accounts/AccountsView,Monitor/BoardView,Pipeline/PipelineView,Memory/MemoryView}.swift; do
    /usr/bin/grep -qF 'PageHeader(page: .' "$file"
done
/usr/bin/grep -qF 'brand: BrandLogos?' "$design/Controls.swift"
/usr/bin/grep -qF 'matchedGeometryEffect' "$design/Segments.swift"
/usr/bin/grep -qF '0.58' "$factory/WorkTimeline.swift"
/usr/bin/grep -qF 'brand: source.client.brand' "$factory/ConversationButtons.swift"
/usr/bin/grep -qF 'static let sidebarWidth: CGFloat = 212' "$design/Theme.swift"
/usr/bin/grep -qF 'static let inspectorWidth: CGFloat = 400' "$design/Theme.swift"
/usr/bin/grep -qF 'event.client.brand.artwork' Sources/MenuPanel/PanelDrawing.swift
/usr/bin/grep -qF 'height: 3.5)' Sources/MenuPanel/PanelDrawing.swift
/usr/bin/grep -qF 'NSWorkspace.shared.icon(forFile: path)' Sources/WorkbenchCore/Memory/MemoryMap.swift
/usr/bin/grep -qF '.accessibilityReduceMotion' "$design/SectionFold.swift"
/usr/bin/grep -qF 'timingCurve(0.77, 0, 0.175, 1, duration: 0.26)' "$design/SectionFold.swift"
/usr/bin/grep -qF '.delay(0.06)' "$design/SectionFold.swift"
/usr/bin/grep -qF '.frame(height: 82)' "$design/DataPrimitives.swift"
/usr/bin/grep -qF 'shade = Color.black.opacity(0)' "$design/Theme.swift"
for file in "$design/Segments" "$design/Controls" "$factory"/{PipelineView,WorkTimeline,LaunchFeedback,FactoryVisuals,FactoryOverview,StageKanban,RelayTrack}; do
    /usr/bin/grep -qF '.accessibilityReduceMotion' "$file.swift"
done
for mark in '✓' '↺' '!'; do /usr/bin/grep -qF "$mark" "$factory/RelayTrack.swift"; done
for effect in .numericText .phaseAnimator; do /usr/bin/grep -qF "$effect" "$factory/FactoryVisuals.swift"; done
print 'PASS V8.0 · white surfaces, neutral hairlines, plain statuses, fixed title sizes, no focus glow, left rails or decorative dots'

plist=Packaging/App.plist
for field in CFBundleName CFBundleDisplayName CFBundleExecutable; do
    [[ "$(/usr/bin/plutil -extract "$field" raw "$plist")" == Meridian ]]
done
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist")" == app.bigbrother.mac ]]
for field in CFBundleVersion CFBundleShortVersionString CFBundleInfoDictionaryVersion; do
    [[ "$(/usr/bin/plutil -extract "$field" raw "$plist")" == 8.0 ]]
done
[[ "$(/usr/bin/plutil -extract LSUIElement raw "$plist")" == false ]]
/usr/bin/grep -qF 'UserDefaults(suiteName: "app.bigbrother.mac")' Sources/Dashboard/DashboardWindow.swift
for source in Sources/Instrument/Activity/LedgerPulse.swift Sources/MeridianCLI/main.swift; do
    /usr/bin/grep -qF 'Library/Application Support/BigBrother' "$source"
done
[[ "$(/usr/bin/plutil -extract CFBundleIconFile raw "$plist")" == AppIcon ]]
prune=(-name .git -o -name .build)
if (( fast )); then prune+=(-o -name dist); fi
old="$(/usr/bin/find . \( $prune \) -prune -o -iname 'Super[A]gent*' -print)"
[[ -z "$old" ]] || { print -u2 "旧品牌文件残留 $old"; exit 1; }
icons=(Packaging/Assets/**/*(.DN))
for file in $icons; do
    case "$file" in
        Packaging/Assets/app-icon-squircle.png) /usr/bin/grep -qF "master=$file" Packaging/build.zsh ;;
        Packaging/Assets/module-icons/menubar-mark.svg) /usr/bin/grep -qF 'asset("menubar-mark.svg")' Sources/MenuPanel/BrandArt.swift ;;
        *.png)
            name=${file:t:r}
            /usr/bin/grep -qE "(ModuleIcon\\(name: |BrandArt\\.image\\()\"$name\"" $surfaces ||
                { print -u2 "未使用的图标 $file"; exit 1; } ;;
        *) print -u2 "多余的图标文件 $file"; exit 1 ;;
    esac
done
[[ $#icons == 3 ]]
print "PASS Meridian 8.0 · Dock enabled, $#icons referenced assets, stable data identity, no legacy files"
if (( ! fast )); then source Tests/BundleChecks.zsh; fi
# One shared list presentation and one field bridge. Catch accidental native styles on all four pages.
if /usr/bin/grep -rnE --include='*.swift' '(^|[^[:alnum:]_])(Menu|Picker|TextField|MenuButton)[[:space:]]*[(<{]|\.bordered([^[:alnum:]_]|$)|\.rail\(|Color\.ink\.frame\(height:[[:space:]]*2' Sources/Dashboard ||
   /usr/bin/grep -rnF --include='*.swift' '.popover(' Sources/Dashboard ||
   /usr/bin/grep -rnF --include='*.swift' 'NSPopover' Sources/Resident Sources/MenuPanel; then
    print -u2 "页面使用了未统一的控件或焦点样式"
    exit 1
fi
if /usr/bin/grep -nE '\.(stroke|border|shadow|hairline)|@FocusState|\.focused\(|var outline' "$design/SelectMenu.swift" ||
   /usr/bin/grep -nE '\.(strokeBorder|hairline|border)\(.*(black|Theme\.(ink|graphite))|\.shadow\(' $chrome ||
   /usr/bin/grep -nE '\.stroke\(.*(black|Theme\.(ink|graphite))' "$design"/{Controls,Segments,SelectMenu}.swift ||
   /usr/bin/grep -nE 'lane\.tools|ProjectMark|TimelineHero|切换任务树' Sources/Dashboard/Pipeline/*.swift ||
   /usr/bin/grep -nE '\.outline' Sources/Dashboard/Pipeline/{DigestView,HistoryView}.swift; then
    print -u2 "下拉触发器出现描边或焦环"
    exit 1
fi
[[ "$(/usr/bin/grep -cF 'SelectAnchor(' "$design/SelectMenu.swift")" == 1 ]]
(( $(wc -l < Sources/MeridianCLI/WorkCommand.swift) <= 120 ))
for item in WorkTimeline:180 FactoryOverview:220 DigestView:150; do
    (( $(wc -l < "Sources/Dashboard/Pipeline/${item%:*}.swift") <= ${item##*:} ))
done
print 'PASS Controls · shared borderless dropdown, text field and button styles'
project="$PWD"
build=(swift build -j 1)
compiler=(xcrun swiftc -j 1 -swift-version 6 -package-name Meridian -parse-as-library -target arm64-apple-macosx15.0)
focused=$(( headerTest || ${@[(I)--benchmark]} || ${@[(I)--capture]} || ${@[(I)--factory]} ))
# 默认卷上 Meridian 和 meridian 同名。快速验证只链接 CLI，四个目标共用一份调试缓存。
if (( fast )); then
    build+=(--scratch-path .build/fast --disable-index-store -debug-info-format none)
    # 测试程序每次都要重新链接，测试源码一次编完。应用仍做增量构建。
    compiler+=(-whole-module-optimization)
    if (( ! headerTest )); then $build --target Resident; $build --target Verify; fi
    $build --target Dashboard
    cliBuild=($build)
else
    build+=(-c release -Xswiftc -enable-testing -Xswiftc -no-whole-module-optimization)
    compiler+=(-O)
    cliBuild=($build --scratch-path .build/checks-cli)
    build+=(--scratch-path .build/checks)
    if (( ! focused )); then
        $build --product Meridian
        $build --product meridian-verify
    fi
    $build --product MeridianDashboard
fi
if (( ! focused )); then
    $cliBuild --product meridian
    testCLI="$($cliBuild --show-bin-path)/meridian"
fi
bin="$($build --show-bin-path)"
compiler+=(-I "$bin/Modules")
objects=()
for module in Instrument WorkbenchCore; do
    for file in Sources/$module/**/*.swift; do objects+=("$bin/$module.build/${file:t}.o"); done
done
if (( ! focused )); then
    $compiler $objects Tests/Fixtures/*.swift Tests/InstrumentTests/*.swift -o "$bin/MeridianChecks"
fi
if (( ! fast || headerTest )); then
    for module in MenuPanel Dashboard; do
        for file in Sources/$module/**/*.swift; do
            [[ "${file:t}" == main.swift ]] || objects+=("$bin/$module.build/${file:t}.o")
        done
    done
    $compiler $objects Tests/Fixtures/*.swift Tests/Interface/*.swift -o "$bin/MeridianInterface"
fi
osTemp="$(getconf DARWIN_USER_TEMP_DIR)"
suite="$(mktemp -d "$osTemp/meridian-checks.XXXXXXXX")"
suite="${suite:A}"
work="$suite/work"
mkdir -m 700 "$work"
trap 'cd /; rmdir "$work" "$suite" 2>/dev/null || true' EXIT
cd "$work"
export TMPDIR="$suite/"
sandbox=(sandbox-exec -D "USERHOME=$HOME" -D "ROOT=$suite" -D "ATOMIC=${osTemp:A}/TemporaryItems"
    -D "AUTH=$HOME/.codex/auth.json" -D "VAULT=$HOME/Library/Application Support/BigBrother/Accounts" -D "DSH=${MERIDIAN_DSH_DIR:-}" -p)
profile='
(version 1)
(allow default)
(deny file-read* (literal (param "AUTH")) (subpath (param "VAULT"))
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
# Only the explicit live audit may read the loopback DSH status.
benchmark=("$fixtures" "$bin/MeridianInterface" "$bin/Meridian" --benchmark)
core="$profile"
if (( ${@[(I)--ledger]} )); then
    benchmark=("$profile" "$bin/MeridianInterface" "$bin/Meridian" --benchmark --ledger)
    core+=$'\n(allow network-outbound (remote ip "localhost:3080"))'
fi
if (( headerTest )); then
    $sandbox "$fixtures" "$bin/MeridianInterface" --capture-qa --chrome
    print "PASS Chrome · 2× PNG · $work"
elif (( ${@[(I)--benchmark]} )); then
    $sandbox "${benchmark[@]}"
elif (( ${@[(I)--factory]} )); then
    MERIDIAN_RELEASE_BINARY="$cli" $sandbox "$fixtures" "$bin/MeridianInterface" "$release" --capture-qa --factory
elif (( ${@[(I)--capture]} )); then
    $sandbox "$fixtures" "$bin/MeridianInterface" "$release" --capture
    if [[ -e "$project/dist/QA" ]]; then
        previous="$(mktemp -d "$project/.build/prior-qa.XXXXXXXX")"
        mv "$project/dist/QA" "$previous/"
    fi
    mv "$work/QA" "$project/dist/QA"
elif (( ${@[(I)--brand-proof]} )); then
    $sandbox "$fixtures" "$bin/MeridianInterface" "$bin/Meridian" --brand-proof
    mv "$work/brands.png" "$project/.build/brands.png"
fi
if (( focused || ${@[(I)--brand-proof]} )); then exit 0; fi
MERIDIAN_TEST_BINARY="$testCLI" $sandbox "$fixtures" "$bin/MeridianChecks"
if (( fast )); then
    print 'PASS Fast · source checks, Swift targets, core tests and isolated CLI'
    exit 0
fi
MERIDIAN_RELEASE_BINARY="$cli" $sandbox "$fixtures" "$bin/MeridianChecks" --cli
print 'PASS Signed CLI · same sandbox suite as the SwiftPM binary'
if (( ${@[(I)--ingest]} || ${@[(I)--writes]} )); then
    # The active resident can append while the tests run. Freeze the same three
    # inputs for catch-up and both write trials. Only their working copies may change.
    ledger="$HOME/Library/Application Support/BigBrother"
    mkdir -m 700 "$work/checkpoint"
    $sandbox "$profile" /bin/cp -c "$ledger"/{history.bin,index.bin,usage.log} "$work/checkpoint/"
    frozen="$profile"'
(deny file-write* (subpath (string-append (param "ROOT") "/work/checkpoint")))
'
    print 'PASS Ledger input · one private read-only checkpoint, separate writer copies'
    if (( ${@[(I)--ingest]} )); then
        $sandbox "$frozen" "$bin/MeridianChecks" --audit-ingestion
    fi
    if (( ${@[(I)--writes]} )); then
        $sandbox "$frozen" "$bin/MeridianChecks" --audit-writes
    fi
    for file in history.bin index.bin usage.log; do /bin/unlink "$work/checkpoint/$file"; done
    rmdir "$work/checkpoint"
fi
if (( ${@[(I)--ledger]} )); then
    $sandbox "$profile" "$bin/meridian-verify" --pipeline
    if [[ ! -r "$HOME/.codex/tokscale-token-report/locked-history.json" || ! -r "$HOME/.dsh/token-overview/active.json" ]]; then
        print -u2 "缺少本机 DSH 账本，无法核对在线和离线基线。"
        exit 1
    fi
    $sandbox "$profile" "$bin/meridian-verify" --reconcile --offline
    $sandbox "$core" "$bin/meridian-verify" --reconcile
    $sandbox "$profile" "$bin/meridian-verify" --replay
fi
# Enable control locators only for the interaction suite, just like the signed screenshot runner.
MERIDIAN_RELEASE_BINARY="$cli" $sandbox "$fixtures" "$bin/MeridianInterface" "$release" --capture-qa
$sandbox "${benchmark[@]}"
if (( ${@[(I)--digest]} )); then
    $sandbox "$profile" "$bin/meridian-verify" --digest
fi
if (( ${@[(I)--measure]} )); then
    $sandbox "$profile" "$bin/MeridianInterface" "$release" --measure
fi
