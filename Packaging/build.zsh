#!/bin/zsh
set -euo pipefail
if [[ -n "${MERIDIAN_DSH_DIR:-}" ]]; then export MERIDIAN_DSH_DIR="${MERIDIAN_DSH_DIR:A}"; fi
cd "${0:A:h:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

# Share repeated arm64 function prologues and epilogues without pruning runtime conformances.
sizeFlags=(-Xlinker -mllvm -Xlinker -enable-merge-functions -Xlinker -mllvm -Xlinker -machine-outliner-reruns=3
           -Xlinker -mllvm -Xlinker -homogeneous-prolog-epilog)
build=(swift build -j 1 --scratch-path .build/packaging -c release --experimental-lto-mode full
       -Xswiftc -Osize -Xswiftc -gnone
       -Xswiftc -Xfrontend -Xswiftc -sil-inline-caller-benefit-reduction-factor -Xswiftc -Xfrontend -Xswiftc 4
       -Xswiftc -Xfrontend -Xswiftc -internalize-at-link)
$build --target Resident
$build --target MeridianCLI
$build --target Dashboard
bin="$($build --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.build.XXXXXXXX")"
app="$stage/Meridian.app"
resident="$app/Contents/MacOS/Meridian"
cli="$app/Contents/MacOS/meridian"
dashboard="$app/Contents/Helpers/MeridianDashboard"
library="$app/Contents/Frameworks/libInstrument.dylib"
core="$app/Contents/Frameworks/libWorkbenchCore.dylib"

resources="$app/Contents/Resources"
icons="$stage/AppIcon.iconset"
mkdir -p "${resident:h}" "${dashboard:h}" "${library:h}" "$resources/Icons" "$icons"
master=Packaging/Assets/app-icon-squircle.png
for side in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if (( scale == 2 )); then suffix="@2x"; fi
        pixels=$(( side * scale ))
        image="$icons/icon_${side}x${side}${suffix}.png"
        if (( pixels == 1024 )); then
            cp -X "$master" "$image"
        else
            sips -z "$pixels" "$pixels" "$master" --out "$image" > /dev/null
        fi
    done
done
iconutil -c icns "$icons" -o "$resources/AppIcon.icns"
xcrun swiftc -j 1 -parse-as-library -swift-version 6 Packaging/Icon.swift -o "$stage/icon"
for side in 128 256 512 1024; do
    image="$icons/icon_${side}x${side}.png"
    quality=99
    if (( side == 1024 )); then
        image="$master"
        quality=45
    fi
    sips -s format jp2 -s formatOptions "$quality" "$image" --out "$stage/$side.jp2" > /dev/null
done
"$stage/icon" "$resources/AppIcon.icns" --compact "$stage"
for image in "$stage"/*.jp2; do unlink "$image"; done
for image in "$icons"/icon_*.png; do unlink "$image"; done
rmdir "$icons"
moduleIcons=(Packaging/Assets/module-icons/*.{png,svg})
install -m 644 $moduleIcons "$resources/Icons/"

# Compile Instrument once for all three clients. Keep every runtime conformance in the private library.
linker=(xcrun swiftc -j 1 -Osize -gnone -target arm64-apple-macosx15.0 -lto=llvm-full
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
    local module=$1
    shift
    local -x LC_ALL=C
    target_objects "$@"
    xcrun nm --quiet -ju $objects | sort -u > "$stage/imports"
    target_objects "$module"
    xcrun nm --quiet -gjU $objects | sort -u | comm -12 - "$stage/imports" | grep '^_' > "$stage/exports"
}
visibility=(-Xlinker -exported_symbols_list -Xlinker "$stage/exports")
library_objects Instrument Resident MenuPanel WorkbenchCore MeridianCLI Dashboard
$linker -emit-library $visibility -module-name Instrument -Xlinker -install_name -Xlinker @loader_path/../Frameworks/libInstrument.dylib \
    $objects -o "$library"
target_objects Resident MenuPanel
link_program Resident "$resident"
# On a case-insensitive volume the lower-case entry already points to the host.
if [[ -e "$cli" ]]; then cli="$app/Contents/Helpers/meridian"; fi
library_objects WorkbenchCore MeridianCLI Dashboard
$linker -emit-library $visibility -module-name WorkbenchCore -Xlinker -install_name -Xlinker @loader_path/../Frameworks/libWorkbenchCore.dylib \
    $objects "$library" -o "$core"
unlink "$stage/imports"
unlink "$stage/exports"
target_objects MeridianCLI
link_program MeridianCLI "$cli" "$core"
target_objects Dashboard MenuPanel
link_program Dashboard "$dashboard" "$core" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist \
    -Xlinker "$PWD/Packaging/DashboardInfo.plist"

mkdir -p "$resources/Router" "$resources/Skills/meridian/references"
install -m 644 Packaging/Router/presets.json "$resources/Router/"
install -m 644 Packaging/Skills/meridian/SKILL.md "$resources/Skills/meridian/"
install -m 644 Packaging/Skills/meridian/references/{account-switching,monitor-board,configure}.md "$resources/Skills/meridian/references/"
install -m 644 Packaging/Skills/AGENTS_SNIPPET.md "$resources/Skills/"
install -m 644 Packaging/App.plist "$app/Contents/Info.plist"
install -m 644 Packaging/LobeHub-LICENSE.txt "$app/Contents/Resources/LobeHub-LICENSE.txt"
install -m 644 Packaging/Bloub-LICENSE.txt "$resources/Bloub-LICENSE.txt"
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
for file in "$library" "$core" "$resident" "$dashboard" "$cli"; do
    xcrun strip -S -x "$file"
done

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
if (( bytes >= 8000000 )); then
    print -u2 "应用共 $bytes 字节，超过 8 MB，未替换旧包"
    exit 1
fi

"$stage/icon" "$resources/AppIcon.icns" "$stage/appicon-preview.png"
unlink "$stage/icon"
mkdir -p dist/Verification
mv "$stage/appicon-preview.png" dist/Verification/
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
