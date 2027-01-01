# 由 run.zsh 在完整验证时加载，进程测试沿用这里核对过的宿主和命令。
set -euo pipefail
[[ ! -e dist/BigBrother.app ]]
bundle="$PWD/dist/Meridian.app"
cmp -s Packaging/App.plist "$bundle/Contents/Info.plist" ||
    { print -u2 '缺少应用包或包内 Info.plist 与源码不符。日常验证请运行 zsh -f Tests/run.zsh --fast。'; exit 1; }
release="$bundle/Contents/MacOS/Meridian"
library="$bundle/Contents/Frameworks/libInstrument.dylib"
core="$bundle/Contents/Frameworks/libWorkbenchCore.dylib"
dashboard="$bundle/Contents/Helpers/MeridianDashboard"
cli="$bundle/Contents/MacOS/meridian"
if [[ -x "$bundle/Contents/Helpers/meridian" ]]; then cli="$bundle/Contents/Helpers/meridian"; fi
[[ -x "$release" && -x "$cli" && ! -e "$bundle/Contents/Resources/Harness" ]]
[[ ! "$release" -ef "$cli" ]]
for key in NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
    value="$(plutil -extract "$key" raw Packaging/DashboardInfo.plist)"
    [[ -n "$value" && "$value" == "$(plutil -extract "$key" raw Packaging/App.plist)" ]]
done
otool -l "$bundle/Contents/Helpers/MeridianDashboard" | grep 'sectname __info_plist' >/dev/null
cmp -s Packaging/Bloub-LICENSE.txt "$bundle/Contents/Resources/Bloub-LICENSE.txt"
cmp -s Packaging/T3Code-LICENSE.txt "$bundle/Contents/Resources/T3Code-LICENSE.txt"
cmp -s Packaging/Router/presets.json "$bundle/Contents/Resources/Router/presets.json"
templates=("$bundle"/Contents/Resources/Skills/**/SKILL.md)
(( $#templates == 1 ))
/usr/bin/cmp -s Packaging/Skills/meridian/SKILL.md "$templates[1]"
for ref in account-switching monitor-board configure client-control; do
    /usr/bin/cmp -s "Packaging/Skills/meridian/references/$ref.md" "$bundle/Contents/Resources/Skills/meridian/references/$ref.md"
done
/usr/bin/cmp -s Packaging/Skills/AGENTS_SNIPPET.md "$bundle/Contents/Resources/Skills/AGENTS_SNIPPET.md"
[[ ! -e "$bundle/Contents/Resources/Skills/antigravity/meridian_quota_recover.py" ]]
for binary in "$release" "$cli" "$dashboard" "$core"; do
    otool -L "$binary" | grep -F '@loader_path/../Frameworks/libInstrument.dylib' >/dev/null
done
for binary in "$cli" "$dashboard"; do
    otool -L "$binary" | grep -F '@loader_path/../Frameworks/libWorkbenchCore.dylib' >/dev/null
done
codesign --verify --strict "$dashboard"
for binary in "$release" "$cli" "$library" "$core"; do
    codesign --verify --strict "$binary"
    links=$(/usr/bin/otool -L "$binary")
    if /usr/bin/grep -Eq '/(SwiftUI|SwiftUICore|Charts|MetalKit|WidgetKit|AVFoundation|AudioToolbox|Speech)\.framework/' <<< "$links"; then exit 1; fi
    if [[ "$binary" == "$library" || "$binary" == "$core" ]]; then continue; fi
    limit=900000
    if [[ "$binary" == "$cli" ]]; then limit=1750000; fi
    (( $(/usr/bin/stat -f %z "$binary") < limit ))
done
codesign --verify --strict --deep "$bundle"
bytes=$(/usr/bin/find "$bundle" -type f -exec /usr/bin/stat -f %z {} + | /usr/bin/awk '{s+=$1} END {print s}')
(( bytes < 10000000 ))
print "PASS Signed bundle · $bytes B · host and CLI within limits and without SwiftUI/Charts"
