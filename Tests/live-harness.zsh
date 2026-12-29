#!/bin/zsh
# Explicit live checks use the worktree's own CLI, without installing or signing the app.
set -euo pipefail
cd "${0:A:h:h}"
umask 077
dir="$PWD/.build/live-harness"
build=(swift build -j 1 --scratch-path .build/fast --disable-index-store -debug-info-format none)
$build --product meridian
bin="$($build --show-bin-path)"
if [[ "${1:-}" == --bootstrap-only ]]; then
    "$bin/meridian" ask --models --json
    exit 0
fi
mkdir -p "$dir"
shots="$(mktemp -d "$(getconf DARWIN_USER_TEMP_DIR)/meridian-live.XXXXXXXX")"
ln -sfn "$bin/meridian" "$dir/meridian"
$build --target Dashboard
objects=()
for module in Instrument WorkbenchCore MenuPanel Dashboard; do
    for file in Sources/$module/**/*.swift; do
        [[ "${file:t}" == main.swift ]] || objects+=("$bin/$module.build/${file:t}.o")
    done
done
xcrun swiftc -j 1 -swift-version 6 -package-name Meridian -parse-as-library -target arm64-apple-macosx15.0 \
    -I "$bin/Modules" $objects Tests/Live/*.swift -o "$dir/HarnessChecks"
"$dir/HarnessChecks" --capture-qa "$shots" "$@"
print "PASS ACP · $shots"
