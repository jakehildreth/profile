#!/usr/bin/env fish

set -g tests 0
set -g failures 0
set -g root (path resolve (dirname (status filename))/..)
set -g sandbox (mktemp -d)
set -g fixtures $sandbox/fixtures
set -g bin $sandbox/bin
set -g fish_exe (command -s fish)
set -g test_path (string join : $bin $PATH)
mkdir -p $bin
cp $root/tests/fixtures/curl $bin/curl
cp $root/tests/fixtures/cp $bin/cp
cp $root/tests/fixtures/chmod $bin/chmod
cp $root/tests/fixtures/cat $bin/cat
cp $root/tests/fixtures/diff $bin/diff
cp $root/tests/fixtures/mktemp $bin/mktemp
cp $root/tests/fixtures/mkdir $bin/mkdir
cp $root/tests/fixtures/tail $bin/tail
chmod +x $bin/curl $bin/cp $bin/chmod $bin/cat $bin/diff $bin/mktemp $bin/mkdir $bin/tail

function check
    set tests (math $tests + 1)
    if test $argv[1] -eq 0
        printf 'ok %s - %s\n' $tests $argv[2]
    else
        set failures (math $failures + 1)
        printf 'not ok %s - %s\n' $tests $argv[2] >&2
    end
end

function fixture
    set -l file $fixtures/$argv[1]
    mkdir -p (dirname $file)
    printf '%b' $argv[2] > $file
end

function make_fixtures
    fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---
name: personal
---
personal v1'
    for name in no-ai-attribution.json no-ai-attribution.sh no-ai-attribution.ps1 no-squash-merge.json no-squash-merge.sh no-squash-merge.ps1
        fixture jakehildreth/jakehildreth/hooks/$name "hook $name\n"
    end
    fixture jakehildreth/jakehildreth/tree.json '{"truncated":false,"tree":[{"type":"blob","path":"skills/writing-voice/SKILL.md"}]}\n'
    fixture jakehildreth/jakehildreth/skills/writing-voice/SKILL.md 'voice v1\n'
    for name in powershell pester csharp
        fixture github/awesome-copilot/instructions/$name.instructions.md "$name instructions\n"
    end
    fixture github/awesome-copilot/instructions/powershell-pester-6.instructions.md 'pester instructions\n'
    for name in CSharpExpert.agent.md csharp-dotnet-janitor.agent.md
        fixture github/awesome-copilot/agents/$name "$name\n"
    end
    for name in pester-migration/SKILL.md pester-migration/references/v3-to-v4.md pester-migration/references/v4-to-v5.md pester-migration/references/v5-to-v6.md csharp-docs/SKILL.md
        fixture github/awesome-copilot/skills/$name "$name\n"
    end
    fixture mattpocock/skills/tree.json '{"truncated":false,"tree":[{"type":"blob","path":"skills/engineering/testing/SKILL.md"}]}\n'
    fixture mattpocock/skills/skills/engineering/testing/SKILL.md 'testing skill\n'
    fixture DietrichGebert/ponytail/tree.json '{"truncated":false,"tree":[{"type":"blob","path":"skills/ponytail/SKILL.md"}]}\n'
    fixture DietrichGebert/ponytail/skills/ponytail/SKILL.md 'ponytail skill\n'
end

function isolated_env
    set -l target $argv[1]
    set -l xdg $target/state
    set -q GAI_TEST_XDG; and set xdg $GAI_TEST_XDG
    set -l write_target $target/.agents/instructions/personal.md
    set -q GAI_TEST_WRITE_TARGET; and set write_target $GAI_TEST_WRITE_TARGET
    set -g test_env HOME=$target TMPDIR=$target/tmp XDG_STATE_HOME=$xdg XDG_CONFIG_HOME=$target/.config XDG_DATA_HOME=$target/.local/share PATH=$test_path GAI_PROFILE=$root/profiles/configdotfish GAI_TEST_FIXTURES=$fixtures GAI_TEST_CURL_LOG=$target/curl.log GAI_TEST_MKTEMP_LOG=$target/mktemp.log GAI_TEST_FAIL_URL_PART="$GAI_TEST_FAIL_URL_PART" GAI_TEST_BARRIER_DIR="$GAI_TEST_BARRIER_DIR" GAI_TEST_TRACE_CP="$GAI_TEST_TRACE_CP" GAI_TEST_FAIL_WRITE="$GAI_TEST_FAIL_WRITE" GAI_TEST_WRITE_TARGET=$write_target GAI_TEST_FAIL_CHMOD="$GAI_TEST_FAIL_CHMOD" GAI_TEST_CHMOD_TARGET="$target/state/gai/gai.log" GAI_TEST_FAIL_APPEND="$GAI_TEST_FAIL_APPEND" GAI_TEST_APPEND_MARKER="$target/append-failed" GAI_TEST_FAIL_DIFF="$GAI_TEST_FAIL_DIFF" GAI_TEST_FAIL_MKDIR="$GAI_TEST_FAIL_MKDIR" GAI_TEST_FAIL_TAIL="$GAI_TEST_FAIL_TAIL" GAI_TEST_FAIL_FIRST_TAIL="$GAI_TEST_FAIL_FIRST_TAIL" GAI_TEST_TAIL_STATE=$target/tail-state GAI_TEST_FAIL_CAT_WRITE="$GAI_TEST_FAIL_CAT_WRITE" GAI_TEST_FAIL_EMPTY_WRITE="$GAI_TEST_FAIL_EMPTY_WRITE" GAI_TEST_FAIL_SOURCE_MKTEMP="$GAI_TEST_FAIL_SOURCE_MKTEMP"
end

function run_gai
    set -g run_home $argv[1]
    set -e argv[1]
    isolated_env $run_home
    env $test_env $fish_exe -c 'source $GAI_PROFILE; gai $argv' -- $argv >$run_home/stdout 2>$run_home/stderr
    set -g run_status $status
end

function all_ordinary_temp_files_removed
    set -l paths (awk -F '\t' '$1 == "" {print $2}' $argv[1]/mktemp.log)
    test (count $paths) -gt 0; or return 1
    for path in $paths
        test ! -e $path; or return 1
    end
end

function payload_for
    awk -v target="file: $argv[2]" '$0 == target {p=1; next} p && (/^file: / || /^\[\+\] / || /^source-success: / || /^\[i\] /) {exit} p' $argv[1]
end

function new_home
    make_fixtures
    set -g home $sandbox/home-$tests-(random)
    mkdir -p $home/tmp
end

function file_mode
    stat -f %Lp $argv[1] 2>/dev/null; or stat -c %a $argv[1]
end

function destination_matches
    set -l target $argv[1]
    set -l mappings instructions/powershell.md=github/awesome-copilot/instructions/powershell.instructions.md instructions/pester.md=github/awesome-copilot/instructions/powershell-pester-6.instructions.md instructions/csharp.md=github/awesome-copilot/instructions/csharp.instructions.md skills/writing-voice/SKILL.md=jakehildreth/jakehildreth/skills/writing-voice/SKILL.md agents/CSharpExpert.agent.md=github/awesome-copilot/agents/CSharpExpert.agent.md agents/csharp-dotnet-janitor.agent.md=github/awesome-copilot/agents/csharp-dotnet-janitor.agent.md skills/testing/SKILL.md=mattpocock/skills/skills/engineering/testing/SKILL.md skills/ponytail/SKILL.md=DietrichGebert/ponytail/skills/ponytail/SKILL.md
    for name in no-ai-attribution.json no-ai-attribution.sh no-ai-attribution.ps1 no-squash-merge.json no-squash-merge.sh no-squash-merge.ps1
        set -a mappings hooks/$name=jakehildreth/jakehildreth/hooks/$name
    end
    for name in pester-migration/SKILL.md pester-migration/references/v3-to-v4.md pester-migration/references/v4-to-v5.md pester-migration/references/v5-to-v6.md csharp-docs/SKILL.md
        set -a mappings skills/$name=github/awesome-copilot/skills/$name
    end
    set -l expected_files instructions/personal.md
    for mapping in $mappings
        set -l pair (string split = -- $mapping)
        cmp -s $fixtures/$pair[2] $target/.agents/$pair[1]; or return 1
        set -a expected_files $pair[1]
    end
    printf 'personal v1' | cmp -s - $target/.agents/instructions/personal.md; or return 1
    printf '%s\n' $expected_files | sort >$target/expected-files
    find $target/.agents -type f | string replace "$target/.agents/" '' | sort >$target/actual-files
    cmp -s $target/expected-files $target/actual-files; or return 1
    printf '%s' '<!-- BEGIN gai (managed block; edits here are overwritten) -->
personal v1
powershell instructions

pester instructions

csharp instructions


<!-- END gai -->
' | cmp -s - $target/AGENTS.md
end

function check_no_side_effects
    check (test ! -e $argv[1]/curl.log; echo $status) 'read-only command performs no downloads'
    check (test ! -e $argv[1]/mktemp.log; echo $status) 'read-only command creates no staging'
    check (test ! -e $argv[1]/.agents; echo $status) 'read-only command creates no destination content'
    check (test ! -e $argv[1]/state; echo $status) 'read-only command creates no state'
end

function check_run_metadata
    set -l log $argv[1]
    set -l expected_status $argv[2]
    set -l expected_files $argv[3]
    check (head -n 5 $log | grep -Eq '^timestamp: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; echo $status) "$expected_status run has UTC start timestamp"
    check (tail -n 6 $log | grep -Eq '^timestamp: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; echo $status) "$expected_status run has UTC end timestamp"
    check (string match -q '*shell: fish*' -- (cat $log); echo $status) "$expected_status run records shell"
    check (grep -Eq '^pid: [0-9]+$' $log; echo $status) "$expected_status run records process ID"
    check (string match -q "*status: $expected_status*" -- (cat $log); echo $status) "$expected_status run records final status"
    check (string match -q "*files-written: $expected_files*" -- (cat $log); echo $status) "$expected_status run records files written"
    check (string match -q '*logging-warnings: 0*' -- (cat $log); echo $status) "$expected_status run records logging warnings"
    check (string match -q '*source-start: jakehildreth*' -- (cat $log); echo $status) "$expected_status run records source start"
end

make_fixtures

new_home
run_gai $home --log-path
check (test $run_status -ne 0; echo $status) 'missing log path fails'
check (test ! -s $home/stdout; echo $status) 'missing log path has no stdout'
check (test -s $home/stderr; echo $status) 'missing log path writes stderr'
check_no_side_effects $home

new_home
run_gai $home --not-an-option
check (test $run_status -eq 2; echo $status) 'invalid option returns status two'
check (test -s $home/stderr; echo $status) 'invalid option writes stderr'
check_no_side_effects $home

new_home
run_gai $home
check (test $run_status -eq 0; echo $status) 'concise update succeeds'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'concise update installs content'
check (test -f $home/state/gai/gai.log; echo $status) 'concise update creates continuous log'
check (not string match -q '*gai.log*' (cat $home/stdout); echo $status) 'concise update omits log path'
check (not string match -q '*@@*' (cat $home/stdout); echo $status) 'concise update omits diffs'
check_run_metadata $home/state/gai/gai.log success 21
if test -f $home/state/gai/gai.log
    check (test (file_mode $home/state/gai/gai.log) = 600; echo $status) 'log is user only'
end

new_home
set -g GAI_TEST_TRACE_CP 1
run_gai $home --verbose
set -e GAI_TEST_TRACE_CP
check (test $run_status -eq 0; echo $status) 'verbose update succeeds'
check (string match -q '*@@*' -- (cat $home/stdout); echo $status) 'verbose update prints unified diff'
check (string match -q '*+personal v1*' -- (cat $home/stdout); echo $status) 'verbose update prints added content'
check (string match -q '*gai.log*' -- (cat $home/stdout); echo $status) 'verbose update prints log path'
check (not string match -q '*\e*' -- (cat $home/stdout); echo $status) 'redirected verbose output has no ANSI color'
check (string match -q '*+personal v1*' -- (cat $home/state/gai/gai.log); echo $status) 'log contains canonical added content'
check (cmp -s (awk '/^--- a.*personal.md$/{p=1} p{print} /^\\+personal v1$/{exit}' $home/stdout | psub) (awk '/^--- a.*personal.md$/{p=1} p{print} /^\\+personal v1$/{exit}' $home/state/gai/gai.log | psub); echo $status) 'preview and log diff payloads match'
check (not string match -q '*\e*' -- (cat $home/state/gai/gai.log); echo $status) 'log has no ANSI color'
set -l diff_line (grep -n -m 1 '@@' $home/stdout | cut -d: -f1)
set -l write_line (grep -n -m 1 'write:.*personal.md' $home/stdout | cut -d: -f1)
check (test -n "$diff_line" -a -n "$write_line" -a $diff_line -lt $write_line; echo $status) 'diff appears before its write'

set -l path_snapshot (mktemp -d)
cp -R $home/.agents $path_snapshot/agents
cp $home/AGENTS.md $path_snapshot/AGENTS.md
cp $home/state/gai/gai.log $path_snapshot/gai.log
cp $home/curl.log $path_snapshot/curl.log
cp $home/mktemp.log $path_snapshot/mktemp.log
run_gai $home --log-path
check (test $run_status -eq 0; echo $status) 'existing log path succeeds'
check (test (cat $home/stdout) = $home/state/gai/gai.log; echo $status) 'log path prints only path'
check (test ! -s $home/stderr; echo $status) 'existing log path has empty stderr'
check (diff -r $path_snapshot/agents $home/.agents >/dev/null; echo $status) 'log path preserves destination tree'
check (cmp -s $path_snapshot/AGENTS.md $home/AGENTS.md; echo $status) 'log path preserves managed Markdown'
check (cmp -s $path_snapshot/gai.log $home/state/gai/gai.log; echo $status) 'log path preserves run log'
check (cmp -s $path_snapshot/curl.log $home/curl.log; echo $status) 'log path performs no downloads'
check (cmp -s $path_snapshot/mktemp.log $home/mktemp.log; echo $status) 'log path creates no staging'

new_home
run_gai $home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---
name: personal
---
personal v2
'
run_gai $home --verbose
check (string match -q '*-personal v1*' -- (cat $home/stdout); echo $status) 'changed file shows removed content'
check (string match -q '*+personal v2*' -- (cat $home/stdout); echo $status) 'changed file shows added content'
check (not string match -q '*\e*' -- (cat $home/stdout); echo $status) 'changed redirected output has no ANSI color'
check (string match -q '*backup: *personal.md.bak.*' -- (cat $home/state/gai/gai.log); echo $status) 'changed file log names backup'
check (string match -q '*personal v1*' -- (cat $home/.agents/instructions/personal.md.bak.*); echo $status) 'backup preserves old bytes'
set -l file_records (grep -c '^file:' $home/state/gai/gai.log)
run_gai $home --verbose
check (not string match -q '*change-kind:*' -- (cat $home/stdout); echo $status) 'unchanged files omitted from preview'
check (test (grep -c '^file:' $home/state/gai/gai.log) = $file_records; echo $status) 'unchanged files omitted from log'
check (test (grep -c '^=== gai run start ===' $home/state/gai/gai.log) = 3; echo $status) 'runs append to one continuous log'
check (string match -q '*shell: fish*' -- (cat $home/state/gai/gai.log); echo $status) 'log records shell'
check (string match -q '*files-written: 0*' -- (cat $home/state/gai/gai.log); echo $status) 'log records final write count'

new_home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md ''
run_gai $home --verbose
check (string match -q '*new empty file*' -- (cat $home/stdout); echo $status) 'new empty file has explicit marker'
check (test ! -s $home/.agents/instructions/personal.md; echo $status) 'new empty file installs empty bytes'
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md 'personal from empty
'
run_gai $home --verbose
check (string match -q '*+personal from empty*' -- (cat $home/stdout); echo $status) 'empty to text uses unified diff'

new_home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md ''
printf 'stdin-sentinel\n' > $home/stdin
isolated_env $home
env $test_env $fish_exe -c 'source $GAI_PROFILE; gai; set rc $status; read -l leftover; printf "leftover:%s\\n" $leftover; exit $rc' <$home/stdin >$home/stdout 2>$home/stderr
check (test $status -eq 0; echo $status) 'empty download succeeds with redirected stdin'
check (string match -q '*leftover:stdin-sentinel*' -- (cat $home/stdout); echo $status) 'empty frontmatter does not consume redirected stdin'
check (test ! -s $home/.agents/instructions/personal.md; echo $status) 'redirected-stdin empty download installs empty bytes'

new_home
run_gai $home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md ''
run_gai $home --verbose
check (string match -q '*-personal v1*' -- (cat $home/stdout); echo $status) 'text to empty uses unified diff'
check (test ! -s $home/.agents/instructions/personal.md; echo $status) 'text to empty installs empty bytes'
payload_for $home/stdout $home/.agents/instructions/personal.md >$home/personal.payload
check (not string match -q '*new empty file*' -- (cat $home/personal.payload); echo $status) 'text to empty has no new-file marker'

new_home
printf '\377' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*binary content diff omitted*' -- (cat $home/stdout); echo $status) 'invalid UTF-8 uses binary marker'
check (cmp -s $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/.agents/instructions/personal.md; echo $status) 'binary write preserves bytes'
printf 'text after binary\n' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*binary content diff omitted*' -- (cat $home/stdout); echo $status) 'binary to text uses binary marker'
printf '\376' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*binary content diff omitted*' -- (cat $home/stdout); echo $status) 'text to binary uses binary marker'
check (cmp -s $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/.agents/instructions/personal.md; echo $status) 'text to binary preserves new bytes'

new_home
printf 'text\0binary\n' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*binary content diff omitted*' -- (cat $home/stdout); echo $status) 'NUL content uses binary marker'
check (cmp -s $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/.agents/instructions/personal.md; echo $status) 'NUL content write preserves bytes'

new_home
printf '\357\273\277personal BOM\n' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*personal BOM*' -- (cat $home/stdout); echo $status) 'UTF-8 BOM content is diffed as text'

new_home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md (string repeat -n 70000 a)
run_gai $home --verbose
check (string match -q '*large text diff omitted*' -- (cat $home/stdout); echo $status) 'large text diff is omitted whole'
check (test (wc -c < $home/.agents/instructions/personal.md) -eq 70000; echo $status) 'large file write is complete'
payload_for $home/stdout $home/.agents/instructions/personal.md >$home/personal.payload
check (not string match -q '*@@*' -- (cat $home/personal.payload); echo $status) 'large diff omission contains no hunks'

new_home
printf '%s\n' '---' 'name: personal' '---' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
string repeat -n 70000 a >> $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
printf '%s\n' (string repeat -n 70000 a) > $home/expected-personal
run_gai $home --verbose
check (test $run_status -eq 0; echo $status) 'large frontmatter instruction succeeds without SIGPIPE rejection'
check (cmp -s $home/expected-personal $home/.agents/instructions/personal.md; echo $status) 'large frontmatter instruction installs full body'
check (string match -q '*large text diff omitted*' -- (cat $home/stdout); echo $status) 'large frontmatter instruction emits large-diff omission'
check (not string match -q '*source-failure: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'large frontmatter instruction keeps source success'

new_home
set -l boundary_dst $home/.agents/instructions/personal.md
set -l boundary_size (math 65536 - 28 - 2 '*' (string length $boundary_dst))
printf '%s\n' (string repeat -n $boundary_size a) > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
payload_for $home/stdout $boundary_dst >$home/personal.payload
check (string match -q '*@@*' -- (cat $home/personal.payload); echo $status) '65536-byte diff retains hunks'
check (not string match -q '*large text diff omitted*' -- (cat $home/personal.payload); echo $status) '65536-byte diff is not omitted'

new_home
set -l boundary_dst $home/.agents/instructions/personal.md
set -l boundary_size (math 65537 - 28 - 2 '*' (string length $boundary_dst))
printf '%s\n' (string repeat -n $boundary_size a) > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
payload_for $home/stdout $boundary_dst >$home/personal.payload
check (string match -q '*large text diff omitted*' -- (cat $home/personal.payload); echo $status) '65537-byte diff is omitted'
check (not string match -q '*@@*' -- (cat $home/personal.payload); echo $status) '65537-byte omission contains no hunks'

new_home
printf 'personal CRLF\r\nwithout final newline' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*\\ No newline at end of file*' -- (cat $home/stdout); echo $status) 'missing final newline is marked'
check (string match -q '*\\ No newline at end of file*' -- (cat $home/state/gai/gai.log); echo $status) 'log preserves newline marker'
check (grep -qF (printf '+personal CRLF\r') $home/stdout; echo $status) 'CRLF diff preserves carriage returns'
check (cmp -s $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/.agents/instructions/personal.md; echo $status) 'CRLF destination bytes are unchanged'

new_home
printf 'old without newline' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home
printf 'new with newline\n' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*-old without newline*' -- (cat $home/stdout); echo $status) 'changed old missing newline shows removed line'
check (test (grep -cF '\ No newline at end of file' $home/stdout) -eq 1; echo $status) 'changed old missing newline is marked'
printf 'final without newline' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*+final without newline*' -- (cat $home/stdout); echo $status) 'changed new missing newline shows added line'
check (test (grep -cF '\ No newline at end of file' $home/stdout) -eq 1; echo $status) 'changed new missing newline is marked'

new_home
printf 'user before\n<!-- BEGIN gai (managed block; edits here are overwritten) -->\nold managed\n<!-- END gai -->\nuser after\n' > $home/AGENTS.md
run_gai $home --verbose
check (string match -q '*-old managed*' -- (cat $home/stdout); echo $status) 'managed Markdown diff removes old block'
check (string match -q '*user before*' -- (cat $home/stdout); echo $status) 'managed Markdown diff includes destination context'
check (string match -q '*user after*' -- (cat $home/AGENTS.md); echo $status) 'managed Markdown preserves user content'

new_home
for i in (seq 1 20)
    printf 'line%s\n' $i
end > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home
cp $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/old-personal
sed 's/^line5$/changed5/' $home/old-personal > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
payload_for $home/stdout $home/.agents/instructions/personal.md >$home/personal.payload
check (string match -q '*@@ -2,7 +2,7 @@*' -- (cat $home/personal.payload); echo $status) 'changed region has three context lines each side'
check (string match -q '* line2*' -- (cat $home/personal.payload); echo $status) 'diff includes first context line'
check (string match -q '* line8*' -- (cat $home/personal.payload); echo $status) 'diff includes last context line'
check (not grep -q '^ line1$' $home/personal.payload; echo $status) 'diff excludes content beyond context'

new_home
for i in (seq 1 20)
    printf 'line%s\n' $i
end > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home
sed -e 's/^line5$/changed5/' -e 's/^line10$/changed10/' $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md > $home/new-personal
cp $home/new-personal $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
payload_for $home/stdout $home/.agents/instructions/personal.md >$home/personal.payload
check (test (grep -c '^@@' $home/personal.payload) -eq 1; echo $status) 'adjacent changed regions merge into one hunk'
check (string match -q '*@@ -2,12 +2,12 @@*' -- (cat $home/personal.payload); echo $status) 'merged hunk has unified coordinates'

new_home
set -g GAI_TEST_XDG relative-state
run_gai $home
set -e GAI_TEST_XDG
check (test -f $home/.local/state/gai/gai.log; echo $status) 'relative XDG path uses home fallback'
check (test ! -e $home/state; echo $status) 'invalid XDG path is not used'

new_home
set -g GAI_TEST_FAIL_URL_PART mattpocock/skills
run_gai $home
set -e GAI_TEST_FAIL_URL_PART
check (test $run_status -eq 1; echo $status) 'partial source failure returns failure'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'partial failure continues other sources'
check (test ! -e $home/.agents/skills/engineering/testing/SKILL.md; echo $status) 'failed source is not distributed'
check (string match -q '*source-failure: mattpocock/skills*' -- (cat $home/state/gai/gai.log); echo $status) 'partial failure logs failed source'
check (string match -q '*source-success: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'partial failure logs successful source'
check (string match -q '*source-success: DietrichGebert/ponytail*' -- (cat $home/state/gai/gai.log); echo $status) 'later source succeeds after partial failure'
check (test -f $home/AGENTS.md; echo $status) 'partial failure still distributes managed Markdown'
check (string match -q "*file: $home/AGENTS.md*" -- (cat $home/state/gai/gai.log); echo $status) 'partial failure logs resulting distributed write'
check (string match -q '*status: failure*' -- (cat $home/state/gai/gai.log); echo $status) 'partial failure logs final failure'
check (string match -q '*error: download https://api.github.com/repos/mattpocock/skills/*' -- (cat $home/state/gai/gai.log); echo $status) 'download failure logs actual URL'
check (string match -q '*error: download * /*' -- (cat $home/state/gai/gai.log); echo $status) 'download failure logs staging path'
set -l source_stages (awk -F '\t' '$1 == "-d" {print $2}' $home/mktemp.log)
set -l stages_removed 1
for stage in $source_stages
    test ! -e $stage; or set stages_removed 0
end
check (test (count $source_stages) -eq 4 -a $stages_removed -eq 1; echo $status) 'all real source staging directories are discarded'
check_run_metadata $home/state/gai/gai.log failure 20

new_home
set -g GAI_TEST_FAIL_MKDIR 1
run_gai $home
set -e GAI_TEST_FAIL_MKDIR
check (test $run_status -eq 1; echo $status) 'staging mkdir failure returns failure'
check (string match -q '*error: staging-mkdir */instructions*' -- (cat $home/state/gai/gai.log); echo $status) 'staging mkdir failure logs destination path'

new_home
set -g GAI_TEST_FAIL_SOURCE_MKTEMP 1
run_gai $home
set -e GAI_TEST_FAIL_SOURCE_MKTEMP
check (test $run_status -eq 1; echo $status) 'source staging allocation failure returns failure'
check (string match -q '*source-start: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'source starts before staging allocation'
check (string match -q '*error: staging-directory jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'source staging allocation failure logs operation'
check (string match -q '*source-failure: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'source staging allocation failure has terminal outcome'

new_home
set -g GAI_TEST_FAIL_TAIL 1
run_gai $home
set -e GAI_TEST_FAIL_TAIL
check (test $run_status -eq 1; echo $status) 'tail staging-write failure returns failure'
check (string match -q '*error: staging-write */instructions/personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'tail staging-write failure logs destination'

new_home
set -g GAI_TEST_FAIL_FIRST_TAIL 1
run_gai $home
set -e GAI_TEST_FAIL_FIRST_TAIL
check (test $run_status -eq 1; echo $status) 'frontmatter scan tail failure returns failure'
check (string match -q '*error: frontmatter-scan */instructions/personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'frontmatter scan failure logs destination'
check (string match -q '*source-failure: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'frontmatter scan failure fails its source'

new_home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---\n'
set -g GAI_TEST_FAIL_EMPTY_WRITE 1
run_gai $home
set -e GAI_TEST_FAIL_EMPTY_WRITE
check (test $run_status -eq 1; echo $status) 'empty staging-file creation failure returns failure'
check (string match -q '*error: staging-write */instructions/personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'staging-file creation failure logs destination'

new_home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md ''
set -g GAI_TEST_FAIL_CAT_WRITE 1
run_gai $home
set -e GAI_TEST_FAIL_CAT_WRITE
check (test $run_status -eq 1; echo $status) 'cat staging-write failure returns failure'
check (string match -q '*error: staging-write */instructions/personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'cat staging-write failure logs destination'

new_home
fixture mattpocock/skills/tree.json '{not-json}\n'
run_gai $home
check (test $run_status -eq 1; echo $status) 'malformed source JSON returns failure'
check (string match -q '*error: parse-json https://api.github.com/repos/mattpocock/skills/*' -- (cat $home/state/gai/gai.log); echo $status) 'malformed JSON logs repository API path'

new_home
fixture mattpocock/skills/tree.json '{"truncated":false,"tree":null}\n'
run_gai $home
check (test $run_status -eq 1; echo $status) 'jq filter failure returns failure'
check (string match -q '*error: jq-filter https://api.github.com/repos/mattpocock/skills/*' -- (cat $home/state/gai/gai.log); echo $status) 'jq filter failure logs repository API path'

new_home
set -g GAI_TEST_FAIL_CHMOD 1
run_gai $home
set -e GAI_TEST_FAIL_CHMOD
check (test $run_status -eq 0; echo $status) 'privacy failure does not block writes'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'privacy failure installs content'
check (test ! -s $home/state/gai/gai.log; echo $status) 'privacy failure prevents log append'
check (string match -q '*could not restrict*' -- (cat $home/stderr); echo $status) 'privacy failure warns'

new_home
set -g GAI_TEST_FAIL_APPEND 1
run_gai $home
set -e GAI_TEST_FAIL_APPEND
check (test $run_status -eq 0; echo $status) 'append failure does not fail update'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'append failure preserves content write'
check (test -f $home/.agents/hooks/no-ai-attribution.sh; echo $status) 'later hook write continues after append failure'
check (test -f $home/.agents/skills/writing-voice/SKILL.md; echo $status) 'later skill write continues after append failure'
check (test -f $home/AGENTS.md; echo $status) 'distributed write continues after append failure'
check (string match -q '*could not append*' -- (cat $home/stderr); echo $status) 'append failure warns'

new_home
run_gai $home unexpected
check (test $run_status -eq 2; echo $status) 'positional argument returns status two'
check (test -s $home/stderr; echo $status) 'positional argument writes stderr'
check_no_side_effects $home
run_gai $home --verbose --log-path
check (test $run_status -eq 2; echo $status) 'conflicting modes return status two'
check (test -s $home/stderr; echo $status) 'conflicting modes write stderr'
check_no_side_effects $home
run_gai $home --help
check (test $run_status -eq 2; echo $status) 'no help interface was added'
check (test -s $home/stderr; echo $status) 'help option writes stderr'
check_no_side_effects $home
run_gai $home -v
check (test $run_status -eq 2; echo $status) 'no short verbose alias was added'
check (test -s $home/stderr; echo $status) 'short option writes stderr'
check_no_side_effects $home

new_home
set -g GAI_TEST_FAIL_WRITE 1
run_gai $home
set -e GAI_TEST_FAIL_WRITE
check (test $run_status -eq 1; echo $status) 'destination write failure returns failure'
check (string match -q '*error: write *personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'destination write failure logs operation and path'
check (string match -q '*source-success: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'destination copy failure follows source success'
check (not string match -q '*source-failure: jakehildreth*' -- (cat $home/state/gai/gai.log); echo $status) 'destination copy failure is not source failure'

new_home
run_gai $home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---
name: personal
---
personal v2
'
set -g GAI_TEST_FAIL_WRITE 1
run_gai $home
set -e GAI_TEST_FAIL_WRITE
check (test $run_status -eq 1; echo $status) 'changed destination write failure returns failure'
check (string match -q '*backup: *personal.md.bak.*' -- (cat $home/state/gai/gai.log); echo $status) 'failed changed write logs actual backup path'
check (string match -q '*personal v1*' -- (cat $home/.agents/instructions/personal.md.bak.*); echo $status) 'failed changed write preserves backup bytes'

new_home
set -g GAI_TEST_FAIL_WRITE 1
set -g GAI_TEST_WRITE_TARGET $home/AGENTS.md
run_gai $home
set -e GAI_TEST_FAIL_WRITE GAI_TEST_WRITE_TARGET
check (test $run_status -eq 1; echo $status) 'AGENTS distribution failure returns failure'
check (string match -q "*error: write $home/AGENTS.md*" -- (cat $home/state/gai/gai.log); echo $status) 'AGENTS distribution failure logs path'
check (string match -q '*status: failure*' -- (cat $home/state/gai/gai.log); echo $status) 'AGENTS distribution failure sets final status'
check (all_ordinary_temp_files_removed $home; echo $status) 'AGENTS failure removes every ordinary temp file'

new_home
mkdir -p $home/.claude
set -g GAI_TEST_FAIL_WRITE 1
set -g GAI_TEST_WRITE_TARGET $home/.claude/CLAUDE.md
run_gai $home
set -e GAI_TEST_FAIL_WRITE GAI_TEST_WRITE_TARGET
check (test $run_status -eq 1; echo $status) 'CLAUDE distribution failure returns failure'
check (string match -q "*error: write $home/.claude/CLAUDE.md*" -- (cat $home/state/gai/gai.log); echo $status) 'CLAUDE distribution failure logs path'
check (all_ordinary_temp_files_removed $home; echo $status) 'CLAUDE failure removes every ordinary temp file'

new_home
mkdir -p $home/.omp/agent
set -g GAI_TEST_FAIL_WRITE 1
set -g GAI_TEST_WRITE_TARGET $home/.omp/agent/AGENTS.md
run_gai $home
set -e GAI_TEST_FAIL_WRITE GAI_TEST_WRITE_TARGET
check (test $run_status -eq 1; echo $status) 'OMP distribution failure returns failure'
check (string match -q "*error: write $home/.omp/agent/AGENTS.md*" -- (cat $home/state/gai/gai.log); echo $status) 'OMP distribution failure logs path'
check (all_ordinary_temp_files_removed $home; echo $status) 'OMP failure removes every ordinary temp file'

new_home
mkdir -p $home/.copilot
set -g GAI_TEST_FAIL_WRITE 1
set -g GAI_TEST_WRITE_TARGET $home/.copilot/instructions/personal.instructions.md
run_gai $home
set -e GAI_TEST_FAIL_WRITE GAI_TEST_WRITE_TARGET
check (test $run_status -eq 1; echo $status) 'Copilot distribution failure returns failure'
check (string match -q "*error: write $home/.copilot/instructions/personal.instructions.md*" -- (cat $home/state/gai/gai.log); echo $status) 'Copilot distribution failure logs path'

new_home
set -g GAI_TEST_FAIL_DIFF 1
run_gai $home --verbose
set -e GAI_TEST_FAIL_DIFF
check (test $run_status -eq 0; echo $status) 'diff generation failure does not block update'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'diff generation failure preserves write'
check (string match -q "*error: diff $home/.agents/instructions/personal.md*" -- (cat $home/state/gai/gai.log); echo $status) 'diff generation failure logs operation and path'
check (string match -q '*diff unavailable*' -- (cat $home/state/gai/gai.log); echo $status) 'diff generation failure leaves explainable log payload'
check (string match -q '*diff unavailable*' -- (cat $home/stdout); echo $status) 'diff generation failure explains missing preview'

new_home
mkdir -p $home/.config/fish $sandbox/decoy-config/fish
cp $root/profiles/configdotfish $home/.config/fish/config.fish
printf 'function gai; return 99; end\n' > $sandbox/decoy-config/fish/config.fish
set -g XDG_CONFIG_HOME $sandbox/decoy-config
set -g XDG_DATA_HOME $sandbox/decoy-data
run_gai $home
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---
name: personal
---
personal v2
'
isolated_env $home
if test (uname -s) = Darwin
    script -q /dev/null env $test_env $fish_exe -ic 'type -q gai; and gai --verbose' >$home/pty-output 2>/dev/null
else
    set -l pty_command "env $test_env $fish_exe -ic 'type -q gai; and gai --verbose'"
    script -q -c $pty_command /dev/null >$home/pty-output 2>/dev/null
end
set -l pty_status $status
check (test $pty_status -eq 0; echo $status) 'native fish startup discovers gai and updates in a terminal'
check (grep -qF (printf '\033[32m+') $home/pty-output; echo $status) 'native terminal added lines are green'
check (grep -qF (printf '\033[31m-') $home/pty-output; echo $status) 'native terminal removed lines are red'
fixture jakehildreth/jakehildreth/.github/copilot-instructions.md '---
name: personal
---
personal v3
'
env $test_env $fish_exe -c 'type -q gai; and gai --verbose' >$home/native-redirect 2>$home/native-redirect-error
check (test $status -eq 0; echo $status) 'native fish startup discovers gai with redirected output'
check (not string match -q '*\e*' -- (cat $home/native-redirect); echo $status) 'native redirected presentation is plain'
check (string match -q '*-personal v2*' -- (cat $home/native-redirect); echo $status) 'native redirected output includes removed text'
check (string match -q '*+personal v3*' -- (cat $home/native-redirect); echo $status) 'native redirected output includes added text'
check (test ! -e $sandbox/decoy-data; echo $status) 'native fish data remains isolated from parent XDG paths'
set -e XDG_CONFIG_HOME XDG_DATA_HOME

new_home
set -l barrier $home/barrier
mkdir -p $barrier
set -g GAI_TEST_BARRIER_DIR $barrier
isolated_env $home
env $test_env $fish_exe -c 'source $GAI_PROFILE; gai' >$home/out-one 2>$home/err-one &
set -l pid_one $last_pid
env $test_env $fish_exe -c 'source $GAI_PROFILE; gai' >$home/out-two 2>$home/err-two &
set -l pid_two $last_pid
set -l wait_deadline (math (date +%s) + 60)
set -l wait_timed_out 0
while kill -0 $pid_one 2>/dev/null; or kill -0 $pid_two 2>/dev/null
    if test (date +%s) -gt $wait_deadline
        set wait_timed_out 1
        kill $pid_one $pid_two 2>/dev/null
        break
    end
    sleep 0.1
end
wait $pid_one
set -l status_one $status
wait $pid_two
set -l status_two $status
set -e GAI_TEST_BARRIER_DIR
check (test $wait_timed_out -eq 0 -a $status_one -eq 0 -a $status_two -eq 0; echo $status) 'bounded concurrent invocations terminate successfully'
check (destination_matches $home; echo $status) 'concurrent invocations leave exact complete destination content'

if test $failures -gt 0
    printf '%s of %s tests failed; sandbox: %s\n' $failures $tests $sandbox >&2
    exit 1
end
rm -rf $sandbox
printf 'all %s tests passed\n' $tests
