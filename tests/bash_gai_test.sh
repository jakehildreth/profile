#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="$ROOT/profiles/dotbashrc"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILURES=0
BASE_PATH="$PATH"

fail() { printf 'not ok - %s\n' "$1" >&2; FAILURES=$((FAILURES + 1)); }
pass() { printf 'ok - %s\n' "$1"; }

run_verbose_raw() {
    FIXTURE_RAW_FILE="$1"
    export FIXTURE_RAW_FILE
    output="$(gai --verbose 2>"$CASE/stderr")"
    status=$?
    unset FIXTURE_RAW_FILE
}

new_case() {
    CASE="$TMP/case-$RANDOM-$RANDOM"
    mkdir -p "$CASE/home" "$CASE/bin" "$CASE/state" "$CASE/tmp"
    HOME="$CASE/home"
    XDG_STATE_HOME="$CASE/state"
    TMPDIR="$CASE/tmp"
    CURL_CALLS="$CASE/curl-calls"
    export HOME XDG_STATE_HOME TMPDIR CURL_CALLS
    cat > "$CASE/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_CALLS"
if [[ -n "${BARRIER_DIR:-}" && ! -e "$BARRIER_DIR/passed.$$" ]]; then
    mkdir -p "$BARRIER_DIR"
    : > "$BARRIER_DIR/ready.$$"
    : > "$BARRIER_DIR/passed.$$"
    while (( $(find "$BARRIER_DIR" -name 'ready.*' | wc -l) < 2 )); do sleep 0.01; done
fi
out=''
while (( $# )); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -H|--connect-timeout) shift 2 ;;
        --create-dirs) shift ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
if [[ "$url" == *api.github.com* ]]; then
    case "$url" in
        *jakehildreth/jakehildreth*) body='{"truncated":false,"tree":[{"type":"blob","path":"skills/writing-voice/SKILL.md"}]}' ;;
        *mattpocock/skills*) body='{"truncated":false,"tree":[{"type":"blob","path":"skills/engineering/testing/SKILL.md"}]}' ;;
        *DietrichGebert/ponytail*) body='{"truncated":false,"tree":[{"type":"blob","path":"skills/ponytail/SKILL.md"}]}' ;;
        *) exit 1 ;;
    esac
    if [[ "${TREE_MODE:-}" == truncated ]]; then body='{"truncated":true,"tree":[]}'; fi
    printf '%s\n' "$body"
    exit 0
fi
if [[ -n "${FAIL_URL_PATTERN:-}" && "$url" == *"$FAIL_URL_PATTERN"* ]]; then
    exit 22
fi
[[ -n "$out" ]] || exit 1
if [[ -n "${MKTEMP_FAIL_ON_URL:-}" && "$url" == *"$MKTEMP_FAIL_ON_URL"* ]]; then
    : > "$MKTEMP_FAIL_MARKER"
fi
mkdir -p "$(dirname "$out")"
if [[ -n "${FIXTURE_RAW_FILE:-}" && "$url" == *hooks/no-ai-attribution.json ]]; then
    cp "$FIXTURE_RAW_FILE" "$out"
    exit 0
fi
case "$url" in
    *copilot-instructions.md)
        if [[ -n "${FIXTURE_PERSONAL_FILE:-}" ]]; then
            cp "${FIXTURE_PERSONAL_FILE}" "$out"
        else
            printf '%s\n' '---' 'applyTo: all' '---' "${FIXTURE_PERSONAL:-personal fixture}" > "$out"
        fi
        ;;
    *powershell-pester-6.instructions.md) printf 'pester fixture\n' > "$out" ;;
    *powershell.instructions.md) printf 'powershell fixture\n' > "$out" ;;
    *csharp.instructions.md) printf 'csharp fixture\n' > "$out" ;;
    *) printf 'fixture: %s\n' "$url" > "$out" ;;
esac
STUB
    chmod +x "$CASE/bin/curl"
    PATH="$CASE/bin:$BASE_PATH"
    export PATH
    # The self-update bootstrap is interactive-only; tests source non-interactively.
    . "$PROFILE"
}

if [[ "${GAI_TEST_PTY_ONLY:-0}" == 1 ]]; then
    new_case
    gai >/dev/null 2>"$CASE/stderr"
    FIXTURE_PERSONAL='terminal change'
    export FIXTURE_PERSONAL
    gai --verbose
    exit $?
fi

new_case
output="$(gai --bogus 2>"$CASE/stderr")"
status=$?
[[ $status -eq 2 && -z "$output" ]] && pass 'invalid option returns status 2 without stdout' || fail 'invalid option returns status 2 without stdout'
[[ -s "$CASE/stderr" ]] && pass 'invalid option writes stderr' || fail 'invalid option writes stderr'
[[ ! -e "$CASE/state/gai" ]] && pass 'invalid option creates no state directory' || fail 'invalid option creates no state directory'
[[ ! -e "$CURL_CALLS" && ! -e "$HOME/.agents" ]] && pass 'invalid option performs no downloads or destination writes' || fail 'invalid option performs no downloads or destination writes'

output="$(gai --log-path 2>"$CASE/stderr")"
status=$?
[[ $status -ne 0 && -z "$output" && ! -e "$CASE/state/gai" && ! -e "$CURL_CALLS" && ! -e "$HOME/.agents" ]] && pass 'missing log path fails without downloads, writes, or state creation' || fail 'missing log path fails without downloads, writes, or state creation'
mkdir -p "$CASE/state/gai"
printf 'existing\n' > "$CASE/state/gai/gai.log"
output="$(gai --log-path 2>"$CASE/stderr")"
status=$?
[[ $status -eq 0 && "$output" == "$CASE/state/gai/gai.log" && ! -e "$CURL_CALLS" && ! -e "$HOME/.agents" ]] && pass 'existing log path prints only its path without downloads or writes' || fail 'existing log path prints only its path without downloads or writes'

output="$(gai 2>"$CASE/stderr")"
status=$?
log="$CASE/state/gai/gai.log"
[[ $status -eq 0 ]] && pass 'concise update succeeds with fixture downloads' || fail "concise update succeeds with fixture downloads: $(cat "$CASE/stderr")"
[[ -f "$HOME/.agents/instructions/personal.md" && -f "$HOME/AGENTS.md" ]] && grep -q 'Read `~/.agents/instructions/personal.md`' "$HOME/AGENTS.md" && ! grep -q 'personal fixture' "$HOME/AGENTS.md" && pass 'update provisions canonical AGENTS without concatenating instructions' || fail 'update provisions canonical AGENTS without concatenating instructions'
[[ -f "$log" ]] && pass 'normal update creates continuous run log' || fail 'normal update creates continuous run log'
[[ "$output" != *"$log"* ]] && pass 'concise update omits log path' || fail 'concise update omits log path'
[[ "$output" != *'--- a/'* && "$output" != *'@@ -'* ]] && pass 'concise update contains no diffs' || fail 'concise update contains no diffs'
if [[ -f "$log" ]]; then
    mode="$(stat -f '%Lp' "$log" 2>/dev/null || stat -c '%a' "$log")"
    [[ "$mode" == 600 ]] && pass 'run log is user-only' || fail 'run log is user-only'
    grep -q 'file path=' "$log" && pass 'run log records changed files' || fail 'run log records changed files'
    grep -q 'status=success' "$log" && pass 'run log records final status' || fail 'run log records final status'
    grep -Eq 'run-start utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z shell=bash pid=[0-9]+' "$log" && pass 'run log records UTC start, shell, and pid' || fail 'run log records UTC start, shell, and pid'
    grep -Eq 'run-end utc=.* status=success files-written=[0-9]+ logging-warnings=0' "$log" && pass 'run log records UTC end, count, and warning metadata' || fail 'run log records UTC end, count, and warning metadata'
    grep -q 'source-start name=jakehildreth' "$log" && grep -q 'source-success name=jakehildreth' "$log" && pass 'run log records source start and success' || fail 'run log records source start and success'
fi

# A second run is quiet about unchanged content; a changed fixture is previewed and logged.
before_lines="$(wc -l < "$log")"
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
[[ $status -eq 0 && "$output" == *"$log"* && "$output" != *'--- a/'* ]] && pass 'verbose unchanged run prints path but no diffs' || fail 'verbose unchanged run prints path but no diffs'
unchanged_records="$(tail -n "+$((before_lines + 1))" "$log")"
[[ "$unchanged_records" != *'file path='* ]] && pass 'unchanged files are omitted from the new log run' || fail 'unchanged files are omitted from the new log run'
FIXTURE_PERSONAL='changed fixture'
export FIXTURE_PERSONAL
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset FIXTURE_PERSONAL
[[ $status -eq 0 && "$output" == *'-personal fixture'* && "$output" == *'+changed fixture'* ]] && pass 'verbose changed run shows unified content diff' || fail 'verbose changed run shows unified content diff'
[[ "$output" != *$'\033['* ]] && pass 'redirected verbose output has no ANSI colors' || fail 'redirected verbose output has no ANSI colors'
[[ -n "$(find "$HOME/.agents/instructions" -name 'personal.md.bak.*' -print -quit)" ]] && pass 'changed file retains backup' || fail 'changed file retains backup'
grep -q 'kind=changed backup=.*personal.md.bak.' "$log" && pass 'changed-file log names backup' || fail 'changed-file log names backup'
canonical="--- a/$HOME/.agents/instructions/personal.md
+++ b/$HOME/.agents/instructions/personal.md
@@ -1 +1 @@
-personal fixture
+changed fixture"
[[ "$output" == *"$canonical"* && "$(cat "$log")" == *"$canonical"* ]] && pass 'preview and log contain the complete identical canonical payload' || fail 'preview and log contain the complete identical canonical payload'
(( $(wc -l < "$log") > before_lines )) && pass 'continuous log appends subsequent runs' || fail 'continuous log appends subsequent runs'

# New empty and binary files retain explicit, bounded representations.
new_case
: > "$CASE/empty"
FIXTURE_PERSONAL_FILE="$CASE/empty"
export FIXTURE_PERSONAL_FILE
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset FIXTURE_PERSONAL_FILE
[[ $status -eq 0 && "$output" == *'new empty file'* ]] && pass 'new empty file has explicit marker' || fail 'new empty file has explicit marker'
new_case
printf '\377\376\000binary' > "$CASE/binary"
run_verbose_raw "$CASE/binary"
[[ $status -eq 0 && "$output" == *'binary content diff omitted'* ]] && pass 'invalid UTF-8 uses binary omission marker' || fail 'invalid UTF-8 uses binary omission marker'
cmp -s "$CASE/binary" "$HOME/.agents/hooks/no-ai-attribution.json" && pass 'binary source bytes are preserved' || fail 'binary source bytes are preserved'

new_case
awk 'BEGIN { for (i = 0; i < 5000; i++) print "abcdefghijklmnopqrstuvwxyz0123456789" }' > "$CASE/large"
FIXTURE_PERSONAL_FILE="$CASE/large"
export FIXTURE_PERSONAL_FILE
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset FIXTURE_PERSONAL_FILE
[[ $status -eq 0 && "$output" == *'large text diff omitted'* && "$output" != *'+abcdefghijklmnopqrstuvwxyz0123456789'* ]] && pass 'large text diff is omitted without partial hunks' || fail 'large text diff is omitted without partial hunks'

new_case
printf 'line one\r\nline two' > "$CASE/crlf"
run_verbose_raw "$CASE/crlf"
[[ $status -eq 0 && "$output" == *'\ No newline at end of file'* ]] && pass 'missing final newline is explicitly marked' || fail 'missing final newline is explicitly marked'

# A failing source does not prevent later sources or distribution.
new_case
FAIL_URL_PATTERN='awesome-copilot'
export FAIL_URL_PATTERN
output="$(gai 2>"$CASE/stderr")"
status=$?
unset FAIL_URL_PATTERN
[[ $status -ne 0 && -f "$HOME/.agents/instructions/personal.md" && -f "$HOME/.agents/skills/ponytail/SKILL.md" && -f "$HOME/AGENTS.md" ]] && pass 'partial source failure continues other sources and canonical AGENTS provisioning' || fail 'partial source failure continues other sources and canonical AGENTS provisioning'
grep -q 'source-failure name=awesome-copilot' "$CASE/state/gai/gai.log" && grep -q 'status=failure' "$CASE/state/gai/gai.log" && pass 'partial failure records source and final failure' || fail 'partial failure records source and final failure'
grep -Eq 'error operation=download url=https://raw.githubusercontent.com/github/awesome-copilot/HEAD/[^ ]+ path=' "$CASE/state/gai/gai.log" && pass 'partial failure logs operation, URL, and path' || fail 'partial failure logs operation, URL, and path'
[[ -z "$(find "$CASE/tmp" -mindepth 1 -print -quit)" ]] && pass 'failed source staging is discarded' || fail 'failed source staging is discarded'

# Relative XDG paths use the home fallback.
new_case
XDG_STATE_HOME='relative/state'
export XDG_STATE_HOME
gai >/dev/null 2>"$CASE/stderr"
[[ -f "$HOME/.local/state/gai/gai.log" && ! -e "$CASE/relative" ]] && pass 'relative XDG state path uses home fallback' || fail 'relative XDG state path uses home fallback'

# Concurrent public commands terminate and leave complete destination bytes.
new_case
BARRIER_DIR="$CASE/barrier"
export BARRIER_DIR
(gai >"$CASE/one.out" 2>"$CASE/one.err") & pid_one=$!
(gai >"$CASE/two.out" 2>"$CASE/two.err") & pid_two=$!
wait "$pid_one"; one_status=$?
wait "$pid_two"; two_status=$?
unset BARRIER_DIR
cat > "$CASE/expected-agents" <<'EOF'
<!-- BEGIN gai (managed block; edits here are overwritten) -->
# Global Agent Instructions

Read `~/.agents/instructions/personal.md` for every task.

Read the other canonical instructions only for relevant work:
- PowerShell code: `~/.agents/instructions/powershell.md`
- Pester tests: `~/.agents/instructions/pester.md`
- C# code: `~/.agents/instructions/csharp.md`

**Email:** jakehildreth@gmail.com (use GitHub noreply 93942157+jakehildreth@users.noreply.github.com for commits when email privacy protection is on)

<!-- END gai -->
EOF
[[ $one_status -eq 0 && $two_status -eq 0 ]] && cmp -s "$CASE/expected-agents" "$HOME/AGENTS.md" && pass 'barrier-synchronized updates terminate with exact canonical AGENTS bytes' || fail 'barrier-synchronized updates terminate with exact canonical AGENTS bytes'

new_case
mkdir -p "$HOME/.omp/agent" "$HOME/.copilot"
gai > /dev/null 2>"$CASE/stderr"
[[ "$(readlink "$HOME/.omp/agent/AGENTS.md")" == "$HOME/AGENTS.md" && "$(readlink "$HOME/.copilot/copilot-instructions.md")" == "$HOME/AGENTS.md" ]] && pass 'update links OMP and Copilot to canonical AGENTS' || fail 'update links OMP and Copilot to canonical AGENTS'

# UTF-8 BOM text remains diffable; empty transitions use ordinary unified diffs.
new_case
printf '\357\273\277bom text\n' > "$CASE/bom"
run_verbose_raw "$CASE/bom"
[[ $status -eq 0 && "$output" == *'@@ -0,0 +1 @@'* && "$output" != *'binary content diff omitted'* ]] && pass 'UTF-8 BOM content receives a text diff' || fail 'UTF-8 BOM content receives a text diff'
: > "$HOME/.agents/hooks/no-ai-attribution.json"
run_verbose_raw "$CASE/bom"
[[ $status -eq 0 && "$output" == *'@@ -0,0 +1 @@'* && "$output" != *'new empty file'* ]] && pass 'empty-to-text transition uses unified diff' || fail 'empty-to-text transition uses unified diff'
: > "$CASE/empty"
run_verbose_raw "$CASE/empty"
[[ $status -eq 0 && "$output" == *'@@ -1 +0,0 @@'* && "$output" != *'new empty file'* ]] && pass 'text-to-empty transition uses unified diff' || fail 'text-to-empty transition uses unified diff'

# Canonical AGENTS updates preserve user content outside the managed block.
new_case
mkdir -p "$HOME"
printf 'user-owned before\n<!-- BEGIN gai -->\nold managed\n<!-- END gai -->\nuser-owned after\n' > "$HOME/AGENTS.md"
FIXTURE_PERSONAL='new managed'
export FIXTURE_PERSONAL
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset FIXTURE_PERSONAL
[[ $status -eq 0 && "$output" == *' user-owned before'* && "$output" == *' user-owned after'* && "$output" == *'+Read `~/.agents/instructions/personal.md` for every task.'* ]] && grep -q 'user-owned before' "$HOME/AGENTS.md" && grep -q 'user-owned after' "$HOME/AGENTS.md" && ! grep -q 'new managed' "$HOME/AGENTS.md" && pass 'canonical AGENTS update preserves user context without concatenation' || fail 'canonical AGENTS update preserves user context without concatenation'

# Valid UTF-8 with NUL bytes is binary, not native-diff input.
new_case
printf 'a\000b\n' > "$CASE/nul"
run_verbose_raw "$CASE/nul"
[[ $status -eq 0 && "$output" == *'binary content diff omitted'* && "$output" != *'Binary files'* ]] && pass 'NUL-containing content uses binary omission marker' || fail 'NUL-containing content uses binary omission marker'

# Diff generation is best effort and cannot prevent installation.
new_case
cat > "$CASE/bin/diff" <<'STUB'
#!/usr/bin/env bash
case "${DIFF_MODE:-}" in
    fail) exit 2 ;;
    large) awk 'BEGIN { for (i = 0; i < 65537; i++) printf "x" }' ;;
    *) exec /usr/bin/diff "$@" ;;
esac
STUB
chmod +x "$CASE/bin/diff"
DIFF_MODE=fail
export DIFF_MODE
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset DIFF_MODE
[[ $status -eq 0 && -f "$HOME/.agents/instructions/personal.md" ]] && pass 'diff failure does not block content writes' || fail 'diff failure does not block content writes'
grep -q 'diff unavailable; continuing' "$CASE/stderr" && pass 'diff failure emits warning' || fail 'diff failure emits warning'
DIFF_MODE=large
FIXTURE_PERSONAL='large boundary change'
export DIFF_MODE FIXTURE_PERSONAL
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset DIFF_MODE FIXTURE_PERSONAL
[[ $status -eq 0 && "$output" == *'large text diff omitted'* ]] && pass '65537-byte complete diff output is omitted' || fail '65537-byte complete diff output is omitted'

# The preview is observable before the corresponding native write.
new_case
gai >/dev/null 2>"$CASE/stderr"
cat > "$CASE/bin/cp" <<'STUB'
#!/usr/bin/env bash
[[ "${2:-}" == */.agents/instructions/personal.md ]] && printf '[write] personal.md\n'
exec /bin/cp "$@"
STUB
chmod +x "$CASE/bin/cp"
hash -r
FIXTURE_PERSONAL='ordered change'
export FIXTURE_PERSONAL
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset FIXTURE_PERSONAL
before_diff="${output%%'-personal fixture'*}"
after_diff="${output#*'-personal fixture'}"
[[ $status -eq 0 && "$before_diff" != *'[write] personal.md'* && "$after_diff" == *'[write] personal.md'* ]] && pass 'diff output precedes its corresponding write' || fail 'diff output precedes its corresponding write'

# Early diff temporary-file failure still emits a canonical omission payload.
new_case
cat > "$CASE/bin/mktemp" <<'STUB'
#!/usr/bin/env bash
[[ -n "${MKTEMP_FAIL_MARKER:-}" && -e "$MKTEMP_FAIL_MARKER" ]] && exit 1
exec /usr/bin/mktemp "$@"
STUB
chmod +x "$CASE/bin/mktemp"
MKTEMP_FAIL_MARKER="$CASE/fail-mktemp"
MKTEMP_FAIL_ON_URL='writing-voice/SKILL.md'
export MKTEMP_FAIL_MARKER MKTEMP_FAIL_ON_URL
output="$(gai --verbose 2>"$CASE/stderr")"
status=$?
unset MKTEMP_FAIL_MARKER MKTEMP_FAIL_ON_URL
[[ -f "$HOME/.agents/instructions/personal.md" && "$output" == *"path: $HOME/.agents/instructions/personal.md"* && "$output" == *'diff unavailable'* ]] && pass 'early diff setup failure preserves omission payload and writes' || fail 'early diff setup failure preserves omission payload and writes'

# Source parsing and instruction transformation failures identify their operation/path.
new_case
TREE_MODE=truncated
export TREE_MODE
gai >/dev/null 2>"$CASE/stderr"
unset TREE_MODE
grep -Eq 'error operation=tree url=https://api.github.com/repos/.+ path=.+ reason=truncated' "$CASE/state/gai/gai.log" && pass 'truncated tree logs operation, API URL, and repository path' || fail 'truncated tree logs operation, API URL, and repository path'
new_case
cat > "$CASE/bin/jq" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$CASE/bin/jq"
gai >/dev/null 2>"$CASE/stderr"
grep -Eq 'error operation=parse path=jakehildreth/jakehildreth' "$CASE/state/gai/gai.log" && pass 'jq failure logs parse operation and repository path' || fail 'jq failure logs parse operation and repository path'
new_case
cat > "$CASE/bin/awk" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$CASE/bin/awk"
gai >/dev/null 2>"$CASE/stderr"
grep -Eq 'error operation=instruction path=.+/instructions/personal.md' "$CASE/state/gai/gai.log" && pass 'instruction failure logs operation and destination path' || fail 'instruction failure logs operation and destination path'

# Cleanup status cannot reject a successful instruction transformation.
new_case
cat > "$CASE/bin/rm" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$CASE/bin/rm"
gai >/dev/null 2>"$CASE/stderr"
status=$?
[[ $status -eq 0 && -f "$HOME/.agents/instructions/personal.md" ]] && pass 'instruction cleanup failure does not reject successful update' || fail 'instruction cleanup failure does not reject successful update'

# Privacy enforcement failure disables appends but never content installation.
new_case
cat > "$CASE/bin/chmod" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == 600 && "${2:-}" == */gai.log ]]; then exit 1; fi
/bin/chmod "$@"
STUB
chmod +x "$CASE/bin/chmod"
enable -n chmod 2>/dev/null || true
hash -r
output="$(gai 2>"$CASE/stderr")"
status=$?
[[ $status -eq 0 && -f "$HOME/.agents/instructions/personal.md" ]] && pass 'privacy failure does not block content writes' || fail 'privacy failure does not block content writes'
grep -q 'private run log unavailable' "$CASE/stderr" && grep -q 'run-end logging-warnings=1' "$CASE/stderr" && pass 'privacy failure emits warning and final warning count' || fail 'privacy failure emits warning and final warning count'
[[ ! -s "$CASE/state/gai/gai.log" ]] && pass 'privacy failure prevents log append' || fail 'privacy failure prevents log append'

# A later append failure also warns and leaves installed content valid.
new_case
cat > "$CASE/bin/touch" <<'STUB'
#!/usr/bin/env bash
/usr/bin/touch "$@" || exit
if [[ "${1:-}" == */gai.log ]]; then
    /bin/rm -f "$1"
    /bin/mkdir "$1"
fi
STUB
chmod +x "$CASE/bin/touch"
hash -r
output="$(gai 2>"$CASE/stderr")"
status=$?
[[ $status -eq 0 && -f "$HOME/.agents/instructions/personal.md" ]] && pass 'append failure does not block content writes' || fail 'append failure does not block content writes'
grep -q 'run log append failed' "$CASE/stderr" && grep -q 'run-end logging-warnings=1' "$CASE/stderr" && pass 'append failure emits warning and final warning count' || fail "append failure emits warning and final warning count: $(cat "$CASE/stderr")"

exit "$FAILURES"
