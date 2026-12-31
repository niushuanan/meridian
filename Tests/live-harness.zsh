#!/bin/zsh
# Explicit live checks use the worktree's own CLI, without installing or signing the app.
set -euo pipefail
cd "${0:A:h:h}"
umask 077
dir="$PWD/.build/live-harness"
source Tests/Compile.zsh
jobs="$(meridian_jobs)"
modCache="$(meridian_module_cache)"
build=(swift build -j "$jobs" --scratch-path .build/fast --disable-index-store -debug-info-format none
    -Xswiftc -module-cache-path -Xswiftc "$modCache")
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
meridian_build_suite HarnessChecks "$dir/HarnessChecks" "$dir/suite-live" "$bin/Modules" "$jobs" "$modCache" \
    -Onone -- "${objects[@]}" -- Tests/Live/*.swift
"$dir/HarnessChecks" --capture-qa "$shots" "$@"
print "PASS ACP · $shots"
