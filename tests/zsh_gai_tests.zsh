#!/usr/bin/env zsh

ROOT="${0:A:h:h}"
bindkey() { :; }
source "$ROOT/profiles/dotzshrc" 2>/dev/null
unfunction bindkey

typeset -g TEST_FAILURES=0
typeset -g TEST_COUNT=0

fail() {
    printf 'not ok - %s\n' "$1" >&2
    TEST_FAILURES=$((TEST_FAILURES + 1))
}

assert_equal() {
    local expected="$1" actual="$2" message="$3"
    [[ "$actual" == "$expected" ]] || fail "$message (expected '$expected', got '$actual')"
}

assert_file_absent() {
    [[ ! -e "$1" ]] || fail "$2"
}

assert_contains() {
    local file="$1" text="$2" message="$3"
    grep -Fq -- "$text" "$file" || fail "$message"
}

assert_not_contains() {
    local file="$1" text="$2" message="$3"
    ! grep -Fq -- "$text" "$file" || fail "$message"
}

assert_line() {
    local file="$1" text="$2" message="$3"
    grep -Fxq -- "$text" "$file" || fail "$message"
}

make_fixture_curl() {
    local relative
    local -a files
    files=(
        .github/copilot-instructions.md
        hooks/no-ai-attribution.json hooks/no-ai-attribution.sh hooks/no-ai-attribution.ps1
        hooks/no-squash-merge.json hooks/no-squash-merge.sh hooks/no-squash-merge.ps1
        skills/writing-voice/SKILL.md
        instructions/powershell.instructions.md instructions/powershell-pester-6.instructions.md
        instructions/csharp.instructions.md agents/CSharpExpert.agent.md agents/csharp-dotnet-janitor.agent.md
        skills/pester-migration/SKILL.md skills/pester-migration/references/v3-to-v4.md
        skills/pester-migration/references/v4-to-v5.md skills/pester-migration/references/v5-to-v6.md
        skills/csharp-docs/SKILL.md skills/engineering/testing/SKILL.md skills/ponytail/SKILL.md
    )
    for relative in "${files[@]}"; do
        mkdir -p "$HOME/fixtures/${relative:h}"
        printf 'fixture %s\n' "$relative" > "$HOME/fixtures/$relative"
    done
    printf 'personal v1\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    cat > "$HOME/bin/curl" <<'STUB'
#!/usr/bin/env zsh
local out='' url="${argv[-1]}" relative payload
local i
if [[ -n "$GAI_STUB_FAIL" && "$url" == *"$GAI_STUB_FAIL"* ]]; then
    exit 22
fi
if [[ -n "$GAI_STUB_BARRIER" ]]; then
    mkdir -p "$GAI_STUB_BARRIER"
    touch "$GAI_STUB_BARRIER/$$"
    local -a arrivals
    local attempt
    for ((attempt = 0; attempt < 100; attempt++)); do
        arrivals=("$GAI_STUB_BARRIER"/*(N))
        (( ${#arrivals[@]} >= 2 )) && break
        sleep 0.05
    done
fi
for ((i = 1; i < $#; i++)); do
    [[ "${argv[i]}" == '-o' ]] && out="${argv[i + 1]}"
done
case "$url" in
    *api.github.com/repos/jakehildreth/*)
        case "$GAI_STUB_TREE_MODE" in
            truncated) payload='{"truncated":true,"tree":[]}' ;;
            empty) payload='{"truncated":false,"tree":[]}' ;;
            *) payload='{"truncated":false,"tree":[{"type":"blob","path":"skills/writing-voice/SKILL.md"}]}' ;;
        esac ;;
    *api.github.com/repos/mattpocock/*)
        payload='{"truncated":false,"tree":[{"type":"blob","path":"skills/engineering/testing/SKILL.md"}]}' ;;
    *api.github.com/repos/DietrichGebert/*)
        payload='{"truncated":false,"tree":[{"type":"blob","path":"skills/ponytail/SKILL.md"}]}' ;;
    */HEAD/*)
        relative="${url##*/HEAD/}"
        [[ -f "$HOME/fixtures/$relative" ]] || exit 22
        if [[ -n "$out" ]]; then
            mkdir -p "${out:h}"
            printf '%s\n' "$out" >> "$HOME/curl.paths"
            cat "$HOME/fixtures/$relative" > "$out"
        else
            cat "$HOME/fixtures/$relative"
        fi
        exit 0 ;;
    *) exit 22 ;;
esac
if [[ -n "$out" ]]; then
    mkdir -p "${out:h}"
    printf '%s\n' "$payload" > "$out"
else
    printf '%s\n' "$payload"
fi
STUB
    chmod +x "$HOME/bin/curl"
}

make_sandbox() {
    TEST_HOME="$(mktemp -d)"
    mkdir -p "$TEST_HOME/bin"
    export HOME="$TEST_HOME"
    export XDG_STATE_HOME="$TEST_HOME/state"
    export PATH="$TEST_HOME/bin:$PATH"
    cat > "$TEST_HOME/bin/curl" <<'STUB'
#!/usr/bin/env zsh
printf 'called\n' >> "$HOME/curl.called"
exit 1
STUB
    chmod +x "$TEST_HOME/bin/curl"
}

test_invalid_arguments_fail_before_downloads() {
    make_sandbox
    local invocation
    for invocation in '--bogus' '--help' '-v' '--dry-run' '--verbose extra' '--log-path extra' '--verbose --log-path'; do
        gai ${=invocation} > "$HOME/out" 2> "$HOME/err"
        local rc=$?
        assert_equal 2 "$rc" "invalid arguments return status 2: $invocation"
        [[ -s "$HOME/err" ]] || fail "invalid arguments write to stderr: $invocation"
    done
    assert_file_absent "$HOME/curl.called" 'invalid arguments do not download'
    assert_file_absent "$HOME/.agents" 'invalid arguments do not write content'
}

test_missing_log_path_is_read_only_failure() {
    make_sandbox
    gai --log-path > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    assert_equal 1 "$rc" 'missing log returns failure'
    assert_equal '' "$(cat "$HOME/out")" 'missing log prints no path'
    assert_file_absent "$HOME/state" 'log-path does not create state directory'
    assert_file_absent "$HOME/curl.called" 'log-path does not download'
    [[ -s "$HOME/err" ]] || fail 'missing log writes to stderr'
}

test_concise_update_writes_private_continuous_log() {
    make_sandbox
    make_fixture_curl
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    assert_equal 0 "$rc" 'concise update succeeds'
    assert_equal 'personal v1' "$(cat "$HOME/.agents/instructions/personal.md")" 'concise update installs content'
    assert_contains "$HOME/out" '[i]' 'concise update retains summary'
    [[ "$(cat "$HOME/out")" != *'gai.log'* ]] || fail 'concise update hides log path'
    [[ "$(cat "$HOME/out")" != *'--- '* ]] || fail 'concise update hides diffs'
    local log="$HOME/state/gai/gai.log"
    grep -Eq '^\[run\] start=.*Z shell=zsh pid=[0-9]+' "$log" || fail 'log records UTC start, shell, and process ID'
    grep -Eq '^\[end\] end=.*Z status=success files-written=[0-9]+ logging-warnings=[0-9]+' "$log" || fail 'log records UTC end, status, count, and warnings'
    assert_contains "$log" '[source] start name=jakehildreth' 'log records source start'
    assert_contains "$log" 'status=success' 'log records final status'
    assert_contains "$log" 'files-written=' 'log records write count'
    assert_contains "$log" 'personal v1' 'log records new-file diff'
    assert_contains "$log" '@@ -0,0 +1 @@' 'new text file diffs against empty old file'
    assert_equal '600' "$(stat -f '%Lp' "$log")" 'log is user-only'
    gai --log-path > "$HOME/path" 2> "$HOME/path.err"
    assert_equal 0 $? 'existing log path succeeds'
    assert_equal "$log" "$(cat "$HOME/path")" 'log-path prints only path'
}

test_unified_diff_uses_three_context_lines() {
    make_sandbox
    make_fixture_curl
    local fixture="$HOME/fixtures/hooks/no-ai-attribution.json"
    printf 'line1\nline2\nline3\nline4\nline5\nline6\nline7\nline8\nline9\nline10\n' > "$fixture"
    gai > /dev/null 2> /dev/null
    sed -i '' 's/line5/changed5/' "$fixture"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'context diff update succeeds'
    assert_contains "$HOME/out" '@@ -2,7 +2,7 @@' 'diff has hunk coordinates'
    assert_contains "$HOME/out" ' line2' 'diff includes three preceding context lines'
    assert_contains "$HOME/out" ' line8' 'diff includes three following context lines'
}

test_unchanged_files_are_omitted_and_log_appends() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    local log="$HOME/state/gai/gai.log"
    local files_before="$(grep -c '^\[file\]' "$log")"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'unchanged verbose update succeeds'
    assert_not_contains "$HOME/out" '--- ' 'unchanged files have no preview'
    assert_equal "$files_before" "$(grep -c '^\[file\]' "$log")" 'unchanged files have no log entries'
    assert_equal 2 "$(grep -c '^\[run\]' "$log")" 'run log appends continuously'
}

test_new_empty_and_empty_transitions() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    local target="$HOME/.agents/hooks/no-ai-attribution.json"
    rm "$target"
    : > "$HOME/fixtures/hooks/no-ai-attribution.json"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'new empty file update succeeds'
    assert_contains "$HOME/out" 'new empty file' 'new empty file has explicit marker'
    assert_contains "$HOME/state/gai/gai.log" 'new empty file' 'new empty marker reaches log'
    printf 'from empty\n' > "$HOME/fixtures/hooks/no-ai-attribution.json"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_contains "$HOME/out" '+from empty' 'empty to text uses unified diff'
    assert_not_contains "$HOME/out" 'new empty file' 'empty to text has no new-empty marker'
    : > "$HOME/fixtures/hooks/no-ai-attribution.json"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_contains "$HOME/out" '-from empty' 'text to empty uses unified diff'
    assert_not_contains "$HOME/out" 'new empty file' 'text to empty has no new-empty marker'
}

test_utf8_bom_crlf_and_missing_newline() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    local fixture="$HOME/fixtures/hooks/no-ai-attribution.json"
    printf '\xEF\xBB\xBFcaf\xC3\xA9\r\nnext line' > "$fixture"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'UTF-8 BOM and CRLF update succeeds'
    assert_contains "$HOME/out" '+café' 'UTF-8 BOM is decoded as text'
    assert_contains "$HOME/out" '+next line' 'CRLF is recognized'
    assert_contains "$HOME/out" '\ No newline at end of file' 'missing final newline is marked'
    assert_not_contains "$HOME/out" 'binary content diff omitted' 'valid UTF-8 is not binary'
    cmp -s "$fixture" "$HOME/.agents/hooks/no-ai-attribution.json" || fail 'writes preserve UTF-8 source bytes'
}

test_binary_and_invalid_utf8_are_omitted() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    local fixture="$HOME/fixtures/hooks/no-ai-attribution.json"
    printf '\xFF\xFE\x00binary' > "$fixture"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'binary update succeeds'
    assert_contains "$HOME/out" 'binary content diff omitted' 'binary preview uses omission marker'
    assert_line "$HOME/out" 'kind=changed' 'binary preview includes change kind'
    assert_contains "$HOME/state/gai/gai.log" 'binary content diff omitted' 'binary log uses omission marker'
    assert_line "$HOME/state/gai/gai.log" 'kind=changed' 'binary log includes change kind'
    assert_not_contains "$HOME/out" '+binary' 'binary content bytes are not printed'
    cmp -s "$fixture" "$HOME/.agents/hooks/no-ai-attribution.json" || fail 'binary source bytes are preserved'
}

test_large_text_diff_is_omitted() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    local fixture="$HOME/fixtures/hooks/no-ai-attribution.json"
    printf '%070000d' 0 > "$fixture"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'large text update succeeds'
    assert_contains "$HOME/out" 'large text diff omitted' 'large preview uses omission marker'
    assert_line "$HOME/out" 'kind=changed' 'large preview includes change kind'
    assert_contains "$HOME/state/gai/gai.log" 'large text diff omitted' 'large log uses omission marker'
    assert_line "$HOME/state/gai/gai.log" 'kind=changed' 'large log includes change kind'
    assert_not_contains "$HOME/out" '@@' 'large diff emits no partial hunks'
    cmp -s "$fixture" "$HOME/.agents/hooks/no-ai-attribution.json" || fail 'large text source bytes are preserved'
}

test_update_preserves_existing_agents() {
    make_sandbox
    make_fixture_curl
    printf 'user-owned context\n' > "$HOME/AGENTS.md"
    printf 'personal v2\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'update with existing AGENTS succeeds'
    assert_contains "$HOME/AGENTS.md" 'user-owned context' 'update preserves user-owned AGENTS context'
    assert_contains "$HOME/AGENTS.md" 'Read `~/.agents/instructions/personal.md`' 'update adds canonical instruction references'
    assert_not_contains "$HOME/AGENTS.md" 'personal v2' 'canonical AGENTS does not concatenate instructions'
}

test_update_links_harnesses_to_canonical_agents() {
    make_sandbox
    make_fixture_curl
    mkdir -p "$HOME/.omp/agent" "$HOME/.copilot"
    gai > /dev/null 2> /dev/null
    assert_equal "$HOME/AGENTS.md" "$(readlink "$HOME/.omp/agent/AGENTS.md")" 'OMP links to canonical AGENTS'
    assert_equal "$HOME/AGENTS.md" "$(readlink "$HOME/.copilot/copilot-instructions.md")" 'Copilot links to canonical AGENTS'
}

test_home_fallback_log_location() {
    make_sandbox
    make_fixture_curl
    export XDG_STATE_HOME='relative/state'
    gai > /dev/null 2> /dev/null
    assert_equal 0 $? 'home fallback update succeeds'
    [[ -f "$HOME/.local/state/gai/gai.log" ]] || fail 'relative XDG path uses home fallback'
    assert_file_absent "$HOME/relative" 'relative XDG path is not used'
}

test_partial_source_failure_continues_and_logs() {
    make_sandbox
    make_fixture_curl
    GAI_STUB_FAIL='awesome-copilot/HEAD/instructions/powershell-pester-6.instructions.md' gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    assert_equal 1 "$rc" 'partial source failure returns failure'
    [[ -f "$HOME/.agents/instructions/personal.md" ]] || fail 'earlier source still installs'
    [[ -f "$HOME/.agents/skills/testing/SKILL.md" ]] || fail 'later source still installs'
    [[ -f "$HOME/AGENTS.md" ]] || fail 'partial failure still provisions canonical AGENTS'
    assert_file_absent "$HOME/.agents/instructions/powershell.md" 'failed source is not distributed'
    local log="$HOME/state/gai/gai.log"
    assert_contains "$log" '[source] failure name=awesome-copilot' 'source failure is logged'
    assert_contains "$log" '[error] operation=download path=https://raw.githubusercontent.com/github/awesome-copilot/HEAD/instructions/powershell-pester-6.instructions.md' 'download error records actual failing URL'
    assert_contains "$log" '[source] success name=mattpocock/skills' 'later source success is logged'
    assert_contains "$log" 'status=failure' 'partial success has failure final status'
    assert_contains "$log" 'files-written=' 'partial success records resulting writes'
    local downloaded
    while IFS= read -r downloaded; do
        assert_file_absent "$downloaded" 'source staging is discarded'
    done < "$HOME/curl.paths"
}

test_truncated_tree_logs_operation_and_url() {
    make_sandbox
    make_fixture_curl
    GAI_STUB_TREE_MODE=truncated gai > "$HOME/out" 2> "$HOME/err"
    assert_equal 1 $? 'truncated tree returns failure'
    assert_contains "$HOME/state/gai/gai.log" '[error] operation=validate-tree path=https://api.github.com/repos/jakehildreth/jakehildreth/git/trees/HEAD?recursive=1' 'truncated tree records operation and API URL'
}

test_jq_failure_logs_operation_and_url() {
    make_sandbox
    make_fixture_curl
    jq() {
        if [[ "$2" == '.tree[]'* ]]; then
            return 1
        fi
        command jq "$@"
    }
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    unfunction jq
    assert_equal 1 "$rc" 'jq failure returns failure'
    assert_contains "$HOME/state/gai/gai.log" '[error] operation=filter-tree path=https://api.github.com/repos/jakehildreth/jakehildreth/git/trees/HEAD?recursive=1' 'jq failure records operation and API URL'
}

test_empty_tree_filter_logs_operation_and_url() {
    make_sandbox
    make_fixture_curl
    GAI_STUB_TREE_MODE=empty gai > "$HOME/out" 2> "$HOME/err"
    assert_equal 1 $? 'empty tree filter returns failure'
    assert_contains "$HOME/state/gai/gai.log" '[error] operation=empty-filter path=https://api.github.com/repos/jakehildreth/jakehildreth/git/trees/HEAD?recursive=1' 'empty filter records operation and API URL'
}

test_staging_failure_records_terminal_source_outcome() {
    make_sandbox
    make_fixture_curl
    mktemp() {
        if [[ "$1" == '-d' ]]; then
            return 1
        fi
        command mktemp "$@"
    }
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    unfunction mktemp
    assert_equal 1 "$rc" 'staging initialization failure returns failure'
    assert_contains "$HOME/state/gai/gai.log" '[source] failure name=jakehildreth: instructions, hooks, skills' 'staging failure records source failure'
    assert_contains "$HOME/state/gai/gai.log" '[error] operation=stage path=' 'staging failure records operation error'
}

test_write_failure_is_logged_and_update_continues() {
    make_sandbox
    make_fixture_curl
    gai > /dev/null 2> /dev/null
    printf 'personal v2\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    cp() {
        if [[ "${argv[-1]}" == "$HOME/.agents/instructions/personal.md" ]]; then
            return 1
        fi
        command -p cp "$@"
    }
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    unfunction cp
    assert_equal 1 "$rc" 'destination write failure returns failure'
    assert_contains "$HOME/state/gai/gai.log" '[error] operation=write path=' 'write error records operation and path'
    assert_contains "$HOME/state/gai/gai.log" '[source] success name=awesome-copilot' 'later sources continue after write failure'
    assert_contains "$HOME/state/gai/gai.log" 'status=failure' 'write failure records final failure'
}

test_terminal_stdout_uses_diff_colors() {
    make_sandbox
    make_fixture_curl
    printf -- '-- old\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    gai > /dev/null 2> /dev/null
    printf -- '++ new\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    script -q /dev/null zsh -c 'bindkey() { :; }; source "$1" 2>/dev/null; unfunction bindkey; gai --verbose' _ "$ROOT/profiles/dotzshrc" > "$HOME/out" 2> "$HOME/err"
    assert_equal 0 $? 'terminal verbose update succeeds'
    grep -Fq $'\e\[31m--- old' "$HOME/out" || fail 'header-like removed content stays red'
    grep -Fq $'\e\[32m+++ new' "$HOME/out" || fail 'header-like added content stays green'
    assert_not_contains "$HOME/state/gai/gai.log" $'\e[' 'terminal colors never reach log'
}

test_privacy_failure_warns_and_writes_continue() {
    make_sandbox
    make_fixture_curl
    chmod() {
        if [[ "$1" == 600 && "$2" == *'/gai.log' ]]; then
            return 1
        fi
        command chmod "$@"
    }
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    unfunction chmod
    assert_equal 0 "$rc" 'privacy failure does not fail update'
    [[ -f "$HOME/.agents/instructions/personal.md" ]] || fail 'privacy failure does not block writes'
    assert_contains "$HOME/err" 'could not enforce private run log' 'privacy failure warns'
    [[ ! -s "$HOME/state/gai/gai.log" ]] || fail 'privacy failure does not append log'
}

test_append_failure_warns_and_writes_continue() {
    make_sandbox
    make_fixture_curl
    chmod() {
        command chmod "$@" || return 1
        if [[ "$1" == 600 && "$2" == *'/gai.log' ]]; then
            rm -f "$2"
            mkdir "$2"
        fi
    }
    gai > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    unfunction chmod
    assert_equal 0 "$rc" 'append failure does not fail update'
    [[ -f "$HOME/.agents/instructions/personal.md" ]] || fail 'append failure does not block writes'
    assert_contains "$HOME/err" 'could not append to run log' 'append failure warns'
}

test_concurrent_public_invocations_terminate() {
    make_sandbox
    make_fixture_curl
    mkdir -p "$HOME/barrier"
    export GAI_STUB_BARRIER="$HOME/barrier"
    zsh -c 'bindkey() { :; }; source "$1" 2>/dev/null; unfunction bindkey; gai' _ "$ROOT/profiles/dotzshrc" > "$HOME/out1" 2> "$HOME/err1" &
    local pid1=$!
    zsh -c 'bindkey() { :; }; source "$1" 2>/dev/null; unfunction bindkey; gai' _ "$ROOT/profiles/dotzshrc" > "$HOME/out2" 2> "$HOME/err2" &
    local pid2=$!
    wait "$pid1"
    local rc1=$?
    wait "$pid2"
    local rc2=$?
    unset GAI_STUB_BARRIER
    assert_equal 0 "$rc1" 'first concurrent invocation succeeds'
    assert_equal 0 "$rc2" 'second concurrent invocation succeeds'
    assert_equal 'personal v1' "$(cat "$HOME/.agents/instructions/personal.md")" 'concurrent writes leave valid content'
}

test_verbose_diff_precedes_write_and_matches_log() {
    make_sandbox
    make_fixture_curl
    cp() {
        printf 'CP %s\n' "${argv[-1]}"
        command -p cp "$@"
    }
    gai > /dev/null 2> /dev/null
    printf 'personal v2\n' > "$HOME/fixtures/.github/copilot-instructions.md"
    gai --verbose > "$HOME/out" 2> "$HOME/err"
    local rc=$?
    assert_equal 0 "$rc" 'verbose update succeeds'
    assert_contains "$HOME/out" 'gai.log' 'verbose update prints log path'
    assert_contains "$HOME/out" '-personal v1' 'verbose update shows removed line'
    assert_contains "$HOME/out" '+personal v2' 'verbose update shows added line'
    local diff_line write_line
    diff_line="$(grep -nF -- '+personal v2' "$HOME/out" | head -1 | cut -d: -f1)"
    write_line="$(grep -nF -- 'CP ' "$HOME/out" | grep -F 'personal.md' | tail -1 | cut -d: -f1)"
    [[ -n "$diff_line" && -n "$write_line" && "$diff_line" -lt "$write_line" ]] || fail "diff precedes destination write (diff '$diff_line', write '$write_line')"
    assert_contains "$HOME/state/gai/gai.log" '-personal v1' 'log contains removed line'
    assert_contains "$HOME/state/gai/gai.log" '+personal v2' 'log contains added line'
    assert_contains "$HOME/state/gai/gai.log" 'backup=' 'changed file records backup path'
    awk '/^--- .*\.agents\/instructions\/personal.md$/{show=1} show{print} show&&/^\+personal v2$/{exit}' "$HOME/out" > "$HOME/preview.diff"
    awk '/^\[file\] .*\.agents\/instructions\/personal.md kind=changed/{entry=1;next} entry&&/^--- /{show=1} show{print} show&&/^\+personal v2$/{exit}' "$HOME/state/gai/gai.log" > "$HOME/log.diff"
    cmp -s "$HOME/preview.diff" "$HOME/log.diff" || fail 'preview and log share canonical diff payload'
    [[ -f "$HOME/.agents/instructions/personal.md.bak.$__GAI_TS" ]] || fail 'changed file backup exists'
    [[ "$(cat "$HOME/out")" != *$'\e['* ]] || fail 'redirected verbose output has no ANSI colors'
    [[ "$(cat "$HOME/state/gai/gai.log")" != *$'\e['* ]] || fail 'log has no ANSI colors'
    unfunction cp
}

run_test() {
    TEST_COUNT=$((TEST_COUNT + 1))
    "$1"
}

run_test test_invalid_arguments_fail_before_downloads
run_test test_missing_log_path_is_read_only_failure
run_test test_concise_update_writes_private_continuous_log
run_test test_verbose_diff_precedes_write_and_matches_log
run_test test_unified_diff_uses_three_context_lines
run_test test_unchanged_files_are_omitted_and_log_appends
run_test test_new_empty_and_empty_transitions
run_test test_utf8_bom_crlf_and_missing_newline
run_test test_binary_and_invalid_utf8_are_omitted
run_test test_large_text_diff_is_omitted
run_test test_update_preserves_existing_agents
run_test test_update_links_harnesses_to_canonical_agents
run_test test_home_fallback_log_location
run_test test_partial_source_failure_continues_and_logs
run_test test_truncated_tree_logs_operation_and_url
run_test test_jq_failure_logs_operation_and_url
run_test test_empty_tree_filter_logs_operation_and_url
run_test test_staging_failure_records_terminal_source_outcome
run_test test_write_failure_is_logged_and_update_continues
run_test test_terminal_stdout_uses_diff_colors
run_test test_privacy_failure_warns_and_writes_continue
run_test test_append_failure_warns_and_writes_continue
run_test test_concurrent_public_invocations_terminate

if (( TEST_FAILURES > 0 )); then
    printf '%s of %s tests failed\n' "$TEST_FAILURES" "$TEST_COUNT" >&2
    exit 1
fi
printf 'ok - %s tests passed\n' "$TEST_COUNT"
