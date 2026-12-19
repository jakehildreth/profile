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
chmod +x $bin/curl $bin/cp $bin/chmod $bin/cat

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

function run_gai
    set -g run_home $argv[1]
    set -e argv[1]
    set -l xdg $run_home/state
    set -q GAI_TEST_XDG; and set xdg $GAI_TEST_XDG
    env HOME=$run_home TMPDIR=$run_home/tmp XDG_STATE_HOME=$xdg PATH=$test_path GAI_PROFILE=$root/profiles/configdotfish GAI_TEST_FIXTURES=$fixtures GAI_TEST_FAIL_URL_PART="$GAI_TEST_FAIL_URL_PART" GAI_TEST_BARRIER_DIR="$GAI_TEST_BARRIER_DIR" GAI_TEST_TRACE_CP="$GAI_TEST_TRACE_CP" GAI_TEST_FAIL_WRITE="$GAI_TEST_FAIL_WRITE" GAI_TEST_WRITE_TARGET="$run_home/.agents/instructions/personal.md" GAI_TEST_FAIL_CHMOD="$GAI_TEST_FAIL_CHMOD" GAI_TEST_CHMOD_TARGET="$run_home/state/gai/gai.log" GAI_TEST_FAIL_APPEND="$GAI_TEST_FAIL_APPEND" GAI_TEST_APPEND_MARKER="$run_home/append-failed" $fish_exe -c 'source $GAI_PROFILE; gai $argv' -- $argv >$run_home/stdout 2>$run_home/stderr
    set -g run_status $status
end

function new_home
    make_fixtures
    set -g home $sandbox/home-$tests-(random)
    mkdir -p $home/tmp
end

function file_mode
    stat -f %Lp $argv[1] 2>/dev/null; or stat -c %a $argv[1]
end

make_fixtures

new_home
run_gai $home --log-path
check (test $run_status -ne 0; echo $status) 'missing log path fails'
check (test ! -s $home/stdout; echo $status) 'missing log path has no stdout'
check (test -s $home/stderr; echo $status) 'missing log path writes stderr'
check (test ! -e $home/state; echo $status) 'missing log path does not create state'

new_home
run_gai $home --not-an-option
check (test $run_status -eq 2; echo $status) 'invalid option returns status two'
check (test ! -e $home/.agents; echo $status) 'invalid option performs no downloads'

new_home
run_gai $home
check (test $run_status -eq 0; echo $status) 'concise update succeeds'
check (test -f $home/.agents/instructions/personal.md; echo $status) 'concise update installs content'
check (test -f $home/state/gai/gai.log; echo $status) 'concise update creates continuous log'
check (not string match -q '*gai.log*' (cat $home/stdout); echo $status) 'concise update omits log path'
check (not string match -q '*@@*' (cat $home/stdout); echo $status) 'concise update omits diffs'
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

run_gai $home --log-path
check (test $run_status -eq 0; echo $status) 'existing log path succeeds'
check (test (cat $home/stdout) = $home/state/gai/gai.log; echo $status) 'log path prints only path'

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
printf '\377' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*binary content diff omitted*' -- (cat $home/stdout); echo $status) 'invalid UTF-8 uses binary marker'
check (cmp -s $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md $home/.agents/instructions/personal.md; echo $status) 'binary write preserves bytes'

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

new_home
printf 'personal CRLF\r\nwithout final newline' > $fixtures/jakehildreth/jakehildreth/.github/copilot-instructions.md
run_gai $home --verbose
check (string match -q '*\\ No newline at end of file*' -- (cat $home/stdout); echo $status) 'missing final newline is marked'
check (string match -q '*\\ No newline at end of file*' -- (cat $home/state/gai/gai.log); echo $status) 'log preserves newline marker'

new_home
printf 'user before\n<!-- BEGIN gai (managed block; edits here are overwritten) -->\nold managed\n<!-- END gai -->\nuser after\n' > $home/AGENTS.md
run_gai $home --verbose
check (string match -q '*-old managed*' -- (cat $home/stdout); echo $status) 'managed Markdown diff removes old block'
check (string match -q '*user before*' -- (cat $home/stdout); echo $status) 'managed Markdown diff includes destination context'
check (string match -q '*user after*' -- (cat $home/AGENTS.md); echo $status) 'managed Markdown preserves user content'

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
check (string match -q '*status: failure*' -- (cat $home/state/gai/gai.log); echo $status) 'partial failure logs final failure'
check (test -z "$(find $home/tmp -mindepth 1 -print -quit)"; echo $status) 'failed source staging is discarded'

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
check (string match -q '*could not append*' -- (cat $home/stderr); echo $status) 'append failure warns'

new_home
run_gai $home unexpected
check (test $run_status -eq 2; echo $status) 'positional argument returns status two'
run_gai $home --verbose --log-path
check (test $run_status -eq 2; echo $status) 'conflicting modes return status two'
run_gai $home --help
check (test $run_status -eq 2; echo $status) 'no help interface was added'
run_gai $home -v
check (test $run_status -eq 2; echo $status) 'no short verbose alias was added'

new_home
set -g GAI_TEST_FAIL_WRITE 1
run_gai $home
set -e GAI_TEST_FAIL_WRITE
check (test $run_status -eq 1; echo $status) 'destination write failure returns failure'
check (string match -q '*error: write *personal.md*' -- (cat $home/state/gai/gai.log); echo $status) 'destination write failure logs operation and path'

new_home
set -l pty_env HOME=$home TMPDIR=$home/tmp XDG_STATE_HOME=$home/state PATH=$test_path GAI_PROFILE=$root/profiles/configdotfish GAI_TEST_FIXTURES=$fixtures
if test (uname -s) = Darwin
    script -q /dev/null env $pty_env $fish_exe -c 'source $GAI_PROFILE; gai --verbose' >$home/pty-output 2>/dev/null
else
    set -l pty_command "env $pty_env $fish_exe -c 'source \$GAI_PROFILE; gai --verbose'"
    script -q -c $pty_command /dev/null >$home/pty-output 2>/dev/null
end
set -l pty_status $status
check (test $pty_status -eq 0; echo $status) 'pseudo-terminal verbose update succeeds'
check (grep -qF (printf '\033[32m+') $home/pty-output; echo $status) 'terminal added lines are green'

new_home
set -l barrier $home/barrier
mkdir -p $barrier
set -l common_env HOME=$home TMPDIR=$home/tmp XDG_STATE_HOME=$home/state PATH=$test_path GAI_PROFILE=$root/profiles/configdotfish GAI_TEST_FIXTURES=$fixtures GAI_TEST_BARRIER_DIR=$barrier
env $common_env $fish_exe -c 'source $GAI_PROFILE; gai' >$home/out-one 2>$home/err-one &
set -l pid_one $last_pid
env $common_env $fish_exe -c 'source $GAI_PROFILE; gai' >$home/out-two 2>$home/err-two &
set -l pid_two $last_pid
wait $pid_one
set -l status_one $status
wait $pid_two
set -l status_two $status
check (test $status_one -eq 0 -a $status_two -eq 0; echo $status) 'concurrent invocations terminate successfully'
check (string match -q '*personal v1*' -- (cat $home/.agents/instructions/personal.md); echo $status) 'concurrent invocations leave valid content'

if test $failures -gt 0
    printf '%s of %s tests failed; sandbox: %s\n' $failures $tests $sandbox >&2
    exit 1
end
rm -rf $sandbox
printf 'all %s tests passed\n' $tests
