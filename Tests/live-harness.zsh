#!/bin/zsh
# --bootstrap-only checks the signed workspace in isolation. The default also runs live Kimi.
set -euo pipefail
cd "${0:A:h:h}"
umask 077
dir="$PWD/.build/live-harness"
shots="$PWD/dist/Verification/DSH"
app="$PWD/dist/Meridian.app"
cli="$app/Contents/Helpers/meridian"
if [[ ! -x "$cli" ]]; then cli="$app/Contents/MacOS/meridian"; fi
[[ ! "$cli" -ef "$app/Contents/MacOS/Meridian" && "$("$cli" --version)" == "meridian 8.0" ]]
/usr/local/bin/node Tests/Live/Bootstrap.mjs "$app/Contents/Resources/Harness/setup.mjs"
if [[ "${1:-}" == --bootstrap-only ]]; then exit 0; fi
mkdir -p "$dir" "$shots"
ln -sfn "$cli" "$dir/meridian"
build=(swift build -j 1 -c release -Xswiftc -enable-testing -Xswiftc -no-whole-module-optimization --scratch-path .build/checks)
$build --product MeridianDashboard
bin="$($build --show-bin-path)"
objects=()
for module in Instrument WorkbenchCore MenuPanel Dashboard; do
    for file in Sources/$module/**/*.swift; do
        [[ "${file:t}" == main.swift ]] || objects+=("$bin/$module.build/${file:t}.o")
    done
done
xcrun swiftc -j 1 -swift-version 6 -package-name Meridian -parse-as-library -target arm64-apple-macosx15.0 \
    -I "$bin/Modules" $objects Tests/Live/*.swift -o "$dir/HarnessChecks"
"$dir/HarnessChecks" --capture-qa "$shots" "$@"
