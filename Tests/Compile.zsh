# Shared parallel compilation, SDK module cache, and incremental test-suite builder.
meridian_jobs() {
    if [[ -n "${MERIDIAN_JOBS:-}" && "$MERIDIAN_JOBS" == <-> && "$MERIDIAN_JOBS" -ge 1 ]]; then
        print -r -- "$MERIDIAN_JOBS"
        return
    fi
    local cores active
    cores="$(/usr/sbin/sysctl -n hw.ncpu 2>/dev/null || print 4)"
    active="$(/bin/ps -axo comm= 2>/dev/null | /usr/bin/grep -Ec '(^|/)(swift-frontend|swift-build)$' || true)"
    if (( active >= 2 )); then
        print 2
    elif (( cores >= 6 )); then
        print 6
    elif (( cores >= 4 )); then
        print 4
    else
        print "$cores"
    fi
}

meridian_module_cache() {
    local common root cache
    common="$(/usr/bin/git rev-parse --git-common-dir 2>/dev/null || true)"
    if [[ -n "$common" ]]; then
        root="${common:A:h}"
    else
        root="$PWD"
    fi
    cache="${MERIDIAN_MODULE_CACHE:-$root/.build/module-cache}"
    mkdir -p "$cache"
    print -r -- "$cache"
}

# Build a standalone test executable incrementally across multiple cores.
# Usage: meridian_build_suite <name> <output> <cacheDir> <modulesDir> <jobs> <moduleCache> <extraFlags...> -- <objects...> -- <sources...>
meridian_build_suite() {
    local name="$1" output="$2" cache="$3" modules="$4" jobs="$5" modCache="$6"
    shift 6
    local -a flags objects sources
    while (( $# )) && [[ "$1" != "--" ]]; do flags+=("$1"); shift; done
    (( $# )) && shift
    while (( $# )) && [[ "$1" != "--" ]]; do objects+=("$1"); shift; done
    (( $# )) && shift
    sources=("$@")

    local sig="$name|$modules|$modCache|${flags[*]}"
    local fileList="${(F)sources}"$'\n'"${(F)objects}"
    local sigFile="$cache/flags.txt" listFile="$cache/files.txt" map="$cache/output-file-map.json"
    local reset=0
    if [[ ! -d "$cache" || ! -f "$sigFile" || "$(<"$sigFile")" != "$sig" ]]; then
        reset=1
    fi
    if (( ! reset )) && [[ -x "$output" && -f "$listFile" && "$(<"$listFile")" == "$fileList" ]]; then
        local fresh=1 f
        for f in "${sources[@]}" "${objects[@]}" "$modules"/*.swiftmodule(N); do
            if [[ "$f" -nt "$output" ]]; then fresh=0; break; fi
        done
        if (( fresh )); then return 0; fi
    fi
    if (( reset )); then
        [[ -d "$cache" ]] && /usr/bin/find "$cache" -delete
        mkdir -p "$cache"
        print -rn -- "$sig" > "$sigFile"
    fi
    print -rn -- "$fileList" > "$listFile"

    local objDir="$cache/obj"
    mkdir -p "$objDir"
    local -a absSources
    local s stem abs entry
    {
        print -r -- "{"
        print -r -- "  \"\": { \"swift-dependencies\": \"$cache/master.swiftdeps\" },"
        local count=${#sources} idx=0
        for s in "${sources[@]}"; do
            (( idx += 1 ))
            abs="${s:A}"
            absSources+=("$abs")
            stem="${s//\//_}"
            stem="${stem%.swift}"
            entry="  \"$abs\": { \"object\": \"$objDir/$stem.o\", \"swift-dependencies\": \"$objDir/$stem.swiftdeps\" }"
            if (( idx < count )); then entry+=","; fi
            print -r -- "$entry"
        done
        print -r -- "}"
    } > "$map"

    xcrun swiftc -j "$jobs" -incremental -output-file-map "$map" \
        -swift-version 6 -package-name Meridian -parse-as-library \
        -target arm64-apple-macosx15.0 -module-name "$name" \
        -module-cache-path "$modCache" -I "$modules" \
        "${flags[@]}" "${absSources[@]}" "${objects[@]}" -o "$output"
}

meridian_parallel_checks() {
    local cliSuite="$(mktemp -d "${scratch:A}/meridian-checks.XXXXXXXX")"
    mkdir -m 700 "$cliSuite/work"
    local -a cliSandbox
    cliSandbox=(sandbox-exec -D "GIT=$project/.git" -D "USERHOME=$HOME" -D "ROOT=$cliSuite" -D "ATOMIC=${osTemp:A}/TemporaryItems"
        -D "AUTH=$HOME/.codex/auth.json" -D "VAULT=$HOME/Library/Application Support/BigBrother/Accounts" -D "DSH=${MERIDIAN_DSH_DIR:-}" -p)
    (
        cd "$cliSuite/work"
        export TMPDIR="$cliSuite/"
        MERIDIAN_RELEASE_BINARY="$cli" "${cliSandbox[@]}" "$fixtures" "$bin/MeridianChecks" --cli
    ) > "$cliSuite/out.log" 2>&1 &
    local cliPid=$!
    ( MERIDIAN_TEST_BINARY="$testCLI" $sandbox "$fixtures" "$bin/MeridianChecks" ) > "$suite/core.log" 2>&1 &
    local corePid=$!
    local uiJobs=$(( jobs > 2 ? jobs - 2 : jobs ))
    (
        cd "$project"
        meridian_build_suite MeridianInterface "$bin/MeridianInterface" "$bin/suite-interface" "$bin/Modules" "$uiJobs" "$modCache" \
            "${suiteFlags[@]}" -- "${uiObjects[@]}" -- Tests/Fixtures/*.swift Tests/Interface/*.swift
    ) &
    local uiBuildPid=$!
    local coreStatus=0 cliStatus=0 uiBuildStatus=0
    wait "$corePid" || coreStatus=$?
    wait "$cliPid" || cliStatus=$?
    wait "$uiBuildPid" || uiBuildStatus=$?
    cat "$suite/core.log"; unlink "$suite/core.log"
    cat "$cliSuite/out.log"; /usr/bin/find "$cliSuite" -delete
    (( coreStatus == 0 && cliStatus == 0 && uiBuildStatus == 0 )) || return 1
}
