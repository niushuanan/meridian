#!/bin/zsh
set -euo pipefail
if [[ -n "${MERIDIAN_DSH_DIR:-}" ]]; then export MERIDIAN_DSH_DIR="${MERIDIAN_DSH_DIR:A}"; fi
cd "${0:A:h:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

# Share repeated arm64 function prologues and epilogues without pruning runtime conformances.
source Tests/Compile.zsh
jobs="$(meridian_jobs)"
modCache="$(meridian_module_cache)"
sizeFlags=(-Xlinker -mllvm -Xlinker -enable-merge-functions -Xlinker -mllvm -Xlinker -machine-outliner-reruns=3
           -Xlinker -mllvm -Xlinker -homogeneous-prolog-epilog)
build=(swift build -j "$jobs" --scratch-path .build/packaging -c release --experimental-lto-mode full
       -Xswiftc -num-threads -Xswiftc "$jobs"
       -Xswiftc -module-cache-path -Xswiftc "$modCache"
       -Xswiftc -Osize -Xswiftc -gnone -Xswiftc -D -Xswiftc RELEASE_BUNDLE
       -Xswiftc -Xfrontend -Xswiftc -sil-inline-caller-benefit-reduction-factor -Xswiftc -Xfrontend -Xswiftc 4
       -Xswiftc -Xfrontend -Xswiftc -internalize-at-link)
mkdir -p dist .build/packaging/icon-cache
stage="$(mktemp -d "$PWD/dist/.build.XXXXXXXX")"
app="$stage/Meridian.app"
resident="$app/Contents/MacOS/Meridian"
cli="$app/Contents/MacOS/meridian"
dashboard="$app/Contents/Helpers/MeridianDashboard"
library="$app/Contents/Frameworks/libInstrument.dylib"
core="$app/Contents/Frameworks/libWorkbenchCore.dylib"
resources="$app/Contents/Resources"
mkdir -p "${resident:h}" "${dashboard:h}" "${library:h}" "$resources/Icons"

master=Packaging/Assets/app-icon-squircle.png
iconCache=.build/packaging/icon-cache
build_icon_cache() {
    if [[ -f "$iconCache/AppIcon.icns" && -f "$iconCache/appicon-preview.png" && \
          "$iconCache/AppIcon.icns" -nt "$master" && "$iconCache/AppIcon.icns" -nt Packaging/Icon.swift && \
          "$iconCache/AppIcon.icns" -nt Packaging/build.zsh ]]; then
        return 0
    fi
    local work="$stage/icon-work" icons="$stage/icon-work/AppIcon.iconset"
    mkdir -p "$icons"
    local side scale suffix pixels image quality
    local -a pids=()
    for side in 16 32 128 256 512; do
        for scale in 1 2; do
            suffix=""; (( scale == 2 )) && suffix="@2x"
            pixels=$(( side * scale ))
            image="$icons/icon_${side}x${side}${suffix}.png"
            if (( pixels == 1024 )); then
                cp -X "$master" "$image" &
            else
                sips -z "$pixels" "$pixels" "$master" --out "$image" > /dev/null &
            fi
            pids+=($!)
        done
    done
    xcrun swiftc -j "$jobs" -module-cache-path "$modCache" -parse-as-library -swift-version 6 \
        Packaging/Icon.swift -o "$work/icon" &
    pids+=($!)
    for p in "${pids[@]}"; do wait "$p"; done
    iconutil -c icns "$icons" -o "$work/AppIcon.icns"
    pids=()
    for side in 128 256 512 1024; do
        image="$icons/icon_${side}x${side}.png"; quality=45
        if (( side == 128 )); then quality=99; fi
        if (( side == 1024 )); then image="$master"; quality=35; fi
        sips -s format jp2 -s formatOptions "$quality" "$image" --out "$work/$side.jp2" > /dev/null &
        pids+=($!)
    done
    for p in "${pids[@]}"; do wait "$p"; done
    "$work/icon" "$work/AppIcon.icns" --compact "$work"
    "$work/icon" "$work/AppIcon.icns" "$work/appicon-preview.png"
    cp -X "$work/AppIcon.icns" "$iconCache/AppIcon.icns"
    cp -X "$work/appicon-preview.png" "$iconCache/appicon-preview.png"
    /usr/bin/find "$work" -delete
}
build_icon_cache &
iconPid=$!

$build --target Resident
$build --target MeridianCLI
$build --target Dashboard
bin="$($build --show-bin-path)"
wait "$iconPid"
cp -X "$iconCache/AppIcon.icns" "$resources/AppIcon.icns"
moduleIcons=(Packaging/Assets/module-icons/*.{png,svg})
install -m 644 $moduleIcons "$resources/Icons/"

# Compile Instrument once for all three clients. Keep every runtime conformance in the private library.
linker=(xcrun swiftc -j "$jobs" -module-cache-path "$modCache" -Osize -gnone -target arm64-apple-macosx15.0 -lto=llvm-full
        -Xlinker -dead_strip -Xlinker -no_function_starts $sizeFlags)
function target_objects {
    # Deleted sources can leave obsolete bitcode in a reused SwiftPM directory.
    local module file
    objects=()
    for module in "$@"; do
        for file in Sources/$module/**/*.swift; do objects+=("$bin/$module.build/${file:t}.bc"); done
    done
}
function link_program {
    local module=$1 output=$2
    shift 2
    $linker -emit-executable -module-name "$module" -Xlinker -no_exported_symbols \
        -Xlinker -alias -Xlinker "_${module}_main" -Xlinker _main $objects "$@" "$library" -o "$output"
}
# Export the symbols referenced by the other targets. Keep Swift metadata and protocol conformances intact.
function library_objects {
    local module=$1 imp="$stage/imports-$1" exp="$stage/exports-$1"
    shift
    local -x LC_ALL=C
    target_objects "$@"
    xcrun nm --quiet -ju $objects | sort -u > "$imp"
    target_objects "$module"
    xcrun nm --quiet -gjU $objects | sort -u | comm -12 - "$imp" | grep '^_' > "$exp"
}
library_objects Instrument Resident MenuPanel WorkbenchCore MeridianCLI Dashboard
$linker -emit-library -Xlinker -exported_symbols_list -Xlinker "$stage/exports-Instrument" \
    -module-name Instrument -Xlinker -install_name -Xlinker @loader_path/../Frameworks/libInstrument.dylib \
    $objects -o "$library"
unlink "$stage/imports-Instrument"
unlink "$stage/exports-Instrument"

# Link Resident and libWorkbenchCore concurrently, then link CLI and Dashboard concurrently.
(
    target_objects Resident MenuPanel
    link_program Resident "$resident"
) &
resPid=$!
(
    library_objects WorkbenchCore MeridianCLI Dashboard
    $linker -emit-library -Xlinker -exported_symbols_list -Xlinker "$stage/exports-WorkbenchCore" \
        -module-name WorkbenchCore -Xlinker -install_name -Xlinker @loader_path/../Frameworks/libWorkbenchCore.dylib \
        $objects "$library" -o "$core"
    unlink "$stage/imports-WorkbenchCore"
    unlink "$stage/exports-WorkbenchCore"
) &
corePid=$!
wait "$resPid"
wait "$corePid"
# On a case-insensitive volume the lower-case entry already points to the host.
if [[ -e "$cli" ]]; then cli="$app/Contents/Helpers/meridian"; fi
(
    target_objects MeridianCLI
    link_program MeridianCLI "$cli" "$core"
) &
cliPid=$!
(
    target_objects Dashboard MenuPanel
    link_program Dashboard "$dashboard" "$core" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist \
        -Xlinker "$PWD/Packaging/DashboardInfo.plist"
) &
dashPid=$!
wait "$cliPid"
wait "$dashPid"

mkdir -p "$resources/Router" "$resources/Skills/meridian/references"
install -m 644 Packaging/Router/presets.json "$resources/Router/"
install -m 644 Packaging/Skills/meridian/SKILL.md "$resources/Skills/meridian/"
install -m 644 Packaging/Skills/meridian/references/{account-switching,monitor-board,configure,client-control}.md "$resources/Skills/meridian/references/"
install -m 644 Packaging/Skills/AGENTS_SNIPPET.md "$resources/Skills/"
install -m 644 Packaging/App.plist "$app/Contents/Info.plist"
install -m 644 Packaging/LobeHub-LICENSE.txt "$app/Contents/Resources/LobeHub-LICENSE.txt"
install -m 644 Packaging/Bloub-LICENSE.txt "$resources/Bloub-LICENSE.txt"
install -m 644 Packaging/T3Code-LICENSE.txt "$resources/T3Code-LICENSE.txt"
install -m 644 Packaging/Yetone-LICENSE.txt "$resources/Yetone-LICENSE.txt"
plutil -lint "$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleDisplayName raw "$app/Contents/Info.plist")" == "Meridian" ]]
[[ "$(plutil -extract CFBundleName raw "$app/Contents/Info.plist")" == "Meridian" ]]
[[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == Meridian ]]
for field in CFBundleShortVersionString CFBundleVersion CFBundleInfoDictionaryVersion; do
    [[ "$(plutil -extract "$field" raw "$app/Contents/Info.plist")" == 8.0 ]]
done
[[ "$(plutil -extract LSUIElement raw "$app/Contents/Info.plist")" == false ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == app.bigbrother.mac ]]
[[ "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" == AppIcon ]]
for image in $moduleIcons; do
    cmp -s "$image" "$resources/Icons/${image:t}"
done
stripPids=()
for file in "$library" "$core" "$resident" "$dashboard" "$cli"; do
    xcrun strip -S -x "$file" &
    stripPids+=($!)
done
for p in "${stripPids[@]}"; do wait "$p"; done

for file in "$library" "$core" "$resident" "$cli"; do
    links="$(otool -L "$file")"
    if /usr/bin/grep -Eq '/(SwiftUI|SwiftUICore|Charts|MetalKit|WidgetKit|AVFoundation|AudioToolbox|Speech)\.framework/' <<< "$links"; then
        print -u2 "程序引入了不允许的界面框架"
        exit 1
    fi
done
otool -L "$dashboard" | grep -q '/Charts\.framework/'
[[ -z "$(find "$app" -name '*.appex' -print -quit)" ]]
identity="${MERIDIAN_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity="Meridian Local Signing"
    /usr/bin/security find-identity -v -p codesigning | grep -Fq "\"$identity\"" || identity=-
fi
if [[ "$identity" == - ]]; then print '签名方式 · ad-hoc'; else print -r -- "签名身份 · $identity"; fi
for target in "$library" "$core" "$cli" "$dashboard" "$app"; do
    codesign --force --sign "$identity" "$target"
done
codesign --verify --strict "$library"
codesign --verify --strict "$core"
codesign --verify --strict "$cli"
codesign --verify --strict "$dashboard"
codesign --verify --strict "$resident"
codesign --verify --strict --deep "$app"
bytes="$(find "$app" -type f -exec stat -f %z {} + | awk '{s+=$1} END {print s}')"
residentSize="$(stat -f %z "$resident")"
cliSize="$(stat -f %z "$cli")"
print "Meridian $residentSize B · meridian $cliSize B · MeridianDashboard $(stat -f %z "$dashboard") B · Instrument $(stat -f %z "$library") B · WorkbenchCore $(stat -f %z "$core") B"
if (( residentSize >= 900000 || cliSize >= 1750000 )); then
    print -u2 "宿主或 CLI 超出单文件体积预算，未替换旧包"
    exit 1
fi
if (( bytes >= 10000000 )); then
    print -u2 "应用共 $bytes 字节，超过 10 MB，未替换旧包"
    exit 1
fi

mkdir -p dist/Verification
cp -X "$iconCache/appicon-preview.png" dist/Verification/appicon-preview.png
probe='(version 1)(allow default)(deny file-write*)(deny network-outbound)
(deny file-read* (subpath (string-append (param "HOME") "/.codex"))
    (subpath (string-append (param "HOME") "/.cc-switch"))
    (subpath (string-append (param "HOME") "/Library/Application Support/BigBrother")))'
if [[ -n "${MERIDIAN_DSH_DIR:-}" ]]; then probe+='(deny file-read* file-write* (subpath (param "DSH")))'; fi
[[ "$(sandbox-exec -D "HOME=$HOME" -D "DSH=${MERIDIAN_DSH_DIR:-}" -p "$probe" "$cli" --version)" == "meridian 8.0" ]]
destination="$PWD/dist/Meridian.app"
if [[ -e "$destination" ]]; then
    previous="$(mktemp -d "$PWD/.build/prior-app.XXXXXXXX")"
    mv "$destination" "$previous/"
    if ! mv "$app" "$destination"; then
        mv "$previous/Meridian.app" "$destination"
        exit 1
    fi
else
    mv "$app" "$destination"
fi
rmdir "$stage"
codesign --verify --strict --deep "$destination"
if [[ -e dist/BigBrother.app ]]; then
    previous="$(mktemp -d "$PWD/.build/prior-app.XXXXXXXX")"
    mv dist/BigBrother.app "$previous/"
    print "V6.0 → $previous/BigBrother.app"
fi
print "PASS · signed helper, host and CLI · resident and CLI without SwiftUI or Charts · no .appex"
print "$destination · $bytes bytes · $(du -sk "$destination" | awk '{print $1}') KiB on disk"
