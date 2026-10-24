#!/usr/bin/env bash
# Automatic run of the 0-shell audit (docs/AUDIT.md), inside Linux / WSL.
#
# Every scenario feeds its commands to 0-shell on stdin, inside a fresh
# sandbox directory, and checks the result. When the audit says "do the same
# in your computer terminal", the same commands also run in real bash (with
# GNU coreutils) in an identical sandbox and the two outputs must match.
#
#   tools/audit-run.sh                 run everything, PASS/FAIL summary
#   tools/audit-run.sh --only F05      run one scenario
#   tools/audit-run.sh --list          id<TAB>question for every scenario
#   tools/audit-run.sh --show F05      question, commands, expected, answer
#   tools/audit-run.sh --markdown      the results as Markdown (checklist)
#   tools/audit-run.sh --build         cargo build --release first
#
# Environment: SHELL_BIN (default: $CARGO_TARGET_DIR or ~/0shell-target,
# release/0-shell), NO_COLOR=1 for plain output.

set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/0shell-target}"
SHELL_BIN="${SHELL_BIN:-$TARGET_DIR/release/0-shell}"

# Compare against GNU coreutils in an en_US locale, like a usual Ubuntu
# desktop. Ubuntu 25.10+ ships the Rust uutils by default; their GNU
# binaries are installed as gnuls, gnucp, ... and linked from ~/gnubin.
if [ -d "$HOME/gnubin" ]; then
    export PATH="$HOME/gnubin:$PATH"
fi
if locale -a 2>/dev/null | grep -qi '^en_US\.utf-\?8$'; then
    export LANG=en_US.UTF-8
else
    export LANG=C.UTF-8
fi
export LC_ALL="$LANG"
unset LS_COLORS

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    GREEN=$'\e[1;32m' RED=$'\e[1;31m' YELLOW=$'\e[1;33m' BLUE=$'\e[1;34m' DIM=$'\e[2m' RESET=$'\e[0m'
else
    GREEN='' RED='' YELLOW='' BLUE='' DIM='' RESET=''
fi

# ---------------------------------------------------------------- helpers

SANDBOX_ROOT=""
cleanup() { [ -n "$SANDBOX_ROOT" ] && rm -rf "$SANDBOX_ROOT"; }
trap cleanup EXIT

# A fresh directory with the same sample content for every run.
new_sandbox() {
    local dir
    dir="$(mktemp -d "$SANDBOX_ROOT/box.XXXXXX")"
    mkdir -p "$dir/home" "$dir/work/docs/notes" "$dir/work/src" "$dir/work/.config"
    printf 'hello from 0-shell\nsecond line\n' > "$dir/work/README.md"
    printf 'fn main() {}\n' > "$dir/work/src/main.rs"
    printf '#!/bin/sh\necho hi\n' > "$dir/work/run.sh"
    chmod +x "$dir/work/run.sh"
    : > "$dir/work/.hidden"
    ln -s docs "$dir/work/docs_link"
    ln -s README.md "$dir/work/readme_link"
    touch -d '2019-03-14 15:09' "$dir/work/src/main.rs"
    echo "$dir"
}

# Strip 0-shell's prompt ("\e[1;34m<cwd>\e[0m $ ") and any color codes.
strip_prompt() {
    sed -E $'s/\x1b\\[1;34m[^\x1b]*\x1b\\[0m \\$ //g; s/\x1b\\[[0-9;]*m//g'
}

# bash prefixes its errors ("bash: line 3: cd: x: ..."), GNU tools quote
# names with ‘’ in UTF-8 locales. Normalise both so only content counts.
normalise() {
    sed -E "s/^bash: line [0-9]+: //; s/[‘’]/'/g"
}

# run_ours <dir> <commands> -> stdout+stderr of 0-shell, prompts removed.
run_ours() {
    (cd "$1/work" && printf '%s\n' "$2" | HOME="$1/home" timeout 10 "$SHELL_BIN" 2>&1) | strip_prompt
}

run_bash() {
    (cd "$1/work" && printf '%s\n' "$2" | HOME="$1/home" timeout 10 bash --norc --noprofile 2>&1) | normalise
}

# Paths differ between the two sandboxes; show both as <sandbox>.
hide_sandbox() { sed "s|$1|<sandbox>|g"; }

ID="" QUESTION="" COMMANDS="" EXPECTED="" ACTUAL="" STATUS="" ANSWER="" MODE=""

pass_if() { if eval "$1"; then STATUS=PASS; else STATUS=FAIL; fi; }

# Same output as bash, in two identical sandboxes.
compare_with_bash() {
    local ours theirs
    ours="$(new_sandbox)"
    theirs="$(new_sandbox)"
    ACTUAL="$(run_ours "$ours" "$COMMANDS" | hide_sandbox "$ours")"
    EXPECTED="$(run_bash "$theirs" "$COMMANDS" | hide_sandbox "$theirs")"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

# Drive 0-shell through a pseudo-terminal (needs python3), for Ctrl+C,
# Ctrl+D and "only runs on Enter". Prints the screen, colors removed.
pty_session() {
    local dir="$1"
    shift
    command -v python3 >/dev/null || { echo "python3 missing"; return 1; }
    HOME="$dir/home" python3 - "$SHELL_BIN" "$dir/work" "$@" <<'PY'
import os, pty, re, select, sys, time
shell, cwd, keys = sys.argv[1], sys.argv[2], sys.argv[3:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(cwd)
    os.execv(shell, [shell])
out = b""
def drain(seconds):
    global out
    end = time.time() + seconds
    while time.time() < end:
        ready, _, _ = select.select([fd], [], [], 0.05)
        if ready:
            try:
                out += os.read(fd, 65536)
            except OSError:
                return
drain(0.4)
for key in keys:
    os.write(fd, key.encode().decode("unicode_escape").encode())
    drain(0.4)
drain(0.4)
done, status = os.waitpid(pid, os.WNOHANG)
if not done:
    os.kill(pid, 9)
    os.waitpid(pid, 0)
    state = "still running"
else:
    state = f"exited with code {os.waitstatus_to_exitcode(status)}"
text = re.sub(rb"\x1b\[[0-9;]*m", b"", out).decode(errors="replace").replace("\r", "")
print(text.rstrip("\n"))
print(f"[0-shell {state}]")
PY
}

# --------------------------------------------------------------- scenarios
# Each scenario sets QUESTION, COMMANDS, ANSWER and fills EXPECTED, ACTUAL
# and STATUS (PASS / FAIL / INFO for bonus features that are not built).

SCENARIOS=(G01 G02 F01 F02 F03 F04 F05 F06 F07 F08 F09 F10 F11 F12 F13 F14 F15 F16 F17
           E01 E02 E03 E04 E05 E06 E07 E08
           B01 B02 B03 B04 B05 B06 B07 B08 B09 B10 B11)

G01() {
    QUESTION="Was the project written in Rust?"
    COMMANDS="find src -type f; grep -A1 '^\[package\]' Cargo.toml"
    ANSWER="Yes: a Cargo project, every source file is src/**/*.rs and the only dependency is the libc crate (raw bindings to the C library, no executables)."
    EXPECTED="only .rs files under src/"
    [ "$MODE" = show ] && return
    ACTUAL="$(cd "$REPO" && find src -type f | sort | tr '\n' ' ')"
    pass_if '! (cd "$REPO" && find src -type f ! -name "*.rs" | grep -q .) && [ -f "$REPO/Cargo.toml" ]'
}

G02() {
    QUESTION="Are the commands implemented from scratch, without calling any external binaries?"
    COMMANDS="grep -rnE 'process::Command|execv|execl|fork\\(|libc::system|posix_spawn' src"
    ANSWER="Yes. Nothing is ever spawned: no std::process::Command, no fork/exec. Each command is a Rust function in src/builtins/ that calls std::fs (open, read_dir, rename, ...) or libc (getpwuid, localtime_r, isatty) directly."
    EXPECTED="no match"
    [ "$MODE" = show ] && return
    ACTUAL="$(cd "$REPO" && grep -rnE 'process::Command|execv|execl|fork\(|libc::system|posix_spawn' src || echo 'no match')"
    pass_if '[ "$ACTUAL" = "no match" ]'
}

F01() {
    QUESTION="Can you confirm that the project runs and displays a unix shell?"
    COMMANDS="./0-shell   (then type: exit)"
    ANSWER="cargo build --release, then ./target/release/0-shell: a prompt appears and every command runs inside our own process."
    EXPECTED="a prompt, exit code 0"
    [ "$MODE" = show ] && return
    local dir raw code
    dir="$(new_sandbox)"
    raw="$(cd "$dir/work" && printf 'exit\n' | HOME="$dir/home" timeout 5 "$SHELL_BIN" 2>&1)"
    code=$?
    ACTUAL="$(printf '%s' "$raw" | sed $'s/\x1b\\[[0-9;]*m//g' | hide_sandbox "$dir") [exit code $code]"
    pass_if '[ $code -eq 0 ] && [[ "$raw" == *"\$ "* ]]'
}

F02() {
    QUESTION="Does the interpreter display at least a simple \`\$\` and wait for a command?"
    COMMANDS="(start 0-shell and wait)"
    ANSWER="The prompt is '<current dir> \$ ' (bonus: it shows the directory, \$HOME as ~). main.rs prints it, flushes stdout, then blocks in read(2) until a line arrives."
    EXPECTED="prompt ending in '\$ ', shell still waiting"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(pty_session "$dir" | hide_sandbox "$dir")"
    pass_if '[[ "$ACTUAL" == *"\$ "* && "$ACTUAL" == *"still running"* ]]'
}

F03() {
    QUESTION="Does the interpreter only validate the command when you press Enter?"
    COMMANDS="type 'echo typed' (no Enter), wait, then press Enter"
    ANSWER="The line is read until '\\n' (input::read_line); nothing runs before Enter. The terminal is in canonical mode, so the kernel only hands the line over on Enter."
    EXPECTED="no output before Enter, 'typed' after Enter"
    [ "$MODE" = show ] && return
    local dir before after
    dir="$(new_sandbox)"
    before="$(pty_session "$dir" 'echo typed' | grep -c '^typed$')"
    after="$(pty_session "$dir" 'echo typed' '\n' | grep -c '^typed$')"
    ACTUAL="lines 'typed' before Enter: $before, after Enter: $after"
    pass_if '[ "$before" = 0 ] && [ "$after" = 1 ]'
}

F04() {
    QUESTION="Does 'exit' terminate properly and give back the parent's shell?"
    COMMANDS=$'exit\necho this-must-not-run'
    ANSWER="exit calls std::process::exit(code) (default 0, 'exit 3' gives 3): the process ends and the parent shell's prompt is back. Lines after it are never read."
    EXPECTED="(no output) [exit code 0]"
    [ "$MODE" = show ] && return
    local dir code
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" "$COMMANDS")"
    (cd "$dir/work" && printf '%s\n' "$COMMANDS" | timeout 5 "$SHELL_BIN" >/dev/null 2>&1)
    code=$?
    ACTUAL="${ACTUAL:-(no output)} [exit code $code]"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

F05() {
    QUESTION="echo \"something!\": is the output exactly the same as the computer terminal?"
    COMMANDS='echo "something!"'
    ANSWER="The tokenizer (parser.rs) removes the double quotes and keeps the text as one word; echo prints its words joined by spaces plus a newline."
    [ "$MODE" = show ] && { EXPECTED="something!"; return; }
    compare_with_bash
}

F06() {
    QUESTION="echo something else (no quotes): exactly the same as the computer terminal?"
    COMMANDS='echo something else'
    ANSWER="Unquoted words are split on whitespace, so echo gets two arguments and joins them with one space."
    [ "$MODE" = show ] && { EXPECTED="something else"; return; }
    compare_with_bash
}

F07() {
    QUESTION="pwd: does the interpreter display the current path?"
    COMMANDS='pwd'
    ANSWER="pwd prints std::env::current_dir(), which is getcwd(3)."
    [ "$MODE" = show ] && { EXPECTED="<sandbox>/work"; return; }
    compare_with_bash
}

F08() {
    QUESTION="mkdir a parent folder with two children, enter the parent and pwd: is the path displayed?"
    COMMANDS=$'mkdir parent\nmkdir parent/child1 parent/child2\ncd parent\npwd\nls'
    ANSWER="mkdir calls mkdir(2) through fs::create_dir for each argument (-p uses create_dir_all); cd is chdir(2) on our own process, so pwd shows the new path."
    [ "$MODE" = show ] && { EXPECTED=$'<sandbox>/work/parent\nchild1\nchild2'; return; }
    compare_with_bash
}

F09() {
    QUESTION="cd dir/of/your/choice: does it take you to the correct path (check with pwd)?"
    COMMANDS=$'cd docs/notes\npwd\ncd ../..\npwd\ncd /tmp\npwd'
    ANSWER="cd must be a builtin: a child process could not change the parent's directory. We call env::set_current_dir (chdir(2)); relative paths, '..' and absolute paths work."
    [ "$MODE" = show ] && { EXPECTED=$'<sandbox>/work/docs/notes\n<sandbox>/work\n/tmp'; return; }
    compare_with_bash
}

F10() {
    QUESTION="cd with no argument: does it take you to the user's home folder?"
    COMMANDS=$'cd\npwd'
    ANSWER="With no argument cd uses \$HOME (like bash); '~' and '~/dir' are expanded too."
    [ "$MODE" = show ] && { EXPECTED="<sandbox>/home  (= \$HOME)"; return; }
    compare_with_bash
}

F11() {
    QUESTION="ls in a directory: is the output similar to the computer terminal?"
    COMMANDS='ls'
    ANSWER="ls reads the directory with read_dir (readdir(3)), hides dot files, sorts like ls in en_US, prints columns on a terminal and one name per line when piped (this test pipes, so: one per line)."
    [ "$MODE" = show ] && { EXPECTED=$'docs\ndocs_link\nREADME.md\nreadme_link\nrun.sh\nsrc'; return; }
    compare_with_bash
}

F12() {
    QUESTION="ls -l -a -F: is the output similar to the computer terminal?"
    COMMANDS=$'ls -l -a -F\nls -laF src docs_link'
    ANSWER="Long format from lstat(2): type+permissions (with setuid/setgid/sticky), links, owner/group via getpwuid/getgrgid, size (or major, minor), mtime via localtime_r, then -F marks / * @ | =. Flags can be split or combined."
    [ "$MODE" = show ] && { EXPECTED="same lines as GNU ls -l -a -F"; return; }
    compare_with_bash
}

F13() {
    QUESTION="mkdir new_folder1 and mkdir new_folder2: were both directories created?"
    COMMANDS=$'mkdir new_folder1\nmkdir new_folder2\nls -d new_folder1 new_folder2'
    ANSWER="Each mkdir is one mkdir(2) call; an existing name gives 'File exists' like GNU."
    EXPECTED="both directories exist"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" $'mkdir new_folder1\nmkdir new_folder2')"
    ACTUAL="${ACTUAL}$(cd "$dir/work" && for d in new_folder1 new_folder2; do [ -d "$d" ] && printf '%s is a directory; ' "$d"; done)"
    pass_if '[ -d "$dir/work/new_folder1" ] && [ -d "$dir/work/new_folder2" ]'
}

F14() {
    QUESTION="Create new_folder1/new_doc.txt, then cp new_doc.txt ../new_folder2: is the copy inside new_folder2?"
    COMMANDS=$'mkdir new_folder1\nmkdir new_folder2\ncd new_folder1\n(create new_doc.txt with some text)\ncp new_doc.txt ../new_folder2\ncat ../new_folder2/new_doc.txt'
    ANSWER="cp uses fs::copy (open + read + write, permissions kept). When the destination is a directory the file keeps its name inside it. (The audit text says ../folder2: the folder created before is new_folder2.)"
    EXPECTED="random text 42"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    mkdir -p "$dir/work/new_folder1" "$dir/work/new_folder2"
    echo "random text 42" > "$dir/work/new_folder1/new_doc.txt"
    ACTUAL="$(run_ours "$dir" $'cd new_folder1\ncp new_doc.txt ../new_folder2\ncat ../new_folder2/new_doc.txt')"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ] && cmp -s "$dir/work/new_folder1/new_doc.txt" "$dir/work/new_folder2/new_doc.txt"'
}

F15() {
    QUESTION="cat new_folder1/new_doc.txt: same output as the computer terminal?"
    COMMANDS=$'cat new_folder1/new_doc.txt\ncat README.md new_folder1/new_doc.txt'
    ANSWER="cat opens each file and copies it to stdout in 32 KiB chunks; with no file it copies stdin until Ctrl+D (Ctrl+C stops it too)."
    [ "$MODE" = show ] && { EXPECTED=$'random text 42\nhello from 0-shell\nsecond line\nrandom text 42'; return; }
    local ours theirs d
    ours="$(new_sandbox)"
    theirs="$(new_sandbox)"
    for d in "$ours" "$theirs"; do
        mkdir -p "$d/work/new_folder1" && echo "random text 42" > "$d/work/new_folder1/new_doc.txt"
    done
    ACTUAL="$(run_ours "$ours" "$COMMANDS")"
    EXPECTED="$(run_bash "$theirs" "$COMMANDS")"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

F16() {
    QUESTION="mv new_folder2 new_folder1: is new_folder2 now inside new_folder1?"
    COMMANDS=$'mkdir new_folder1\nmkdir new_folder2\nmv new_folder2 new_folder1\nls new_folder1'
    ANSWER="mv is rename(2): when the destination is a directory, the source moves inside it. Across filesystems (EXDEV) it falls back to copy + delete."
    [ "$MODE" = show ] && { EXPECTED="new_folder2  (and ./new_folder2 is gone)"; return; }
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" "$COMMANDS")"
    EXPECTED="new_folder2"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ] && [ -d "$dir/work/new_folder1/new_folder2" ] && [ ! -e "$dir/work/new_folder2" ]'
}

F17() {
    QUESTION="rm -r new_folder1: was the directory removed?"
    COMMANDS=$'mkdir new_folder1\nmkdir new_folder1/new_folder2\nrm new_folder1\nrm -r new_folder1\nls new_folder1'
    ANSWER="Without -r a directory is refused ('Is a directory'); with -r it is removed recursively (fs::remove_dir_all = unlink + rmdir bottom-up). Symlinks are removed, never followed."
    [ "$MODE" = show ] && { EXPECTED=$'rm: cannot remove \'new_folder1\': Is a directory\nls: cannot access \'new_folder1\': No such file or directory'; return; }
    compare_with_bash
}

# Extra stability checks (subject: "handles user errors, invalid input").
E01() {
    QUESTION="Unknown command prints: Command '<name>' not found"
    COMMANDS=$'something\nsomething else here'
    ANSWER="Anything that is not a builtin reaches the default arm of the match in builtins/mod.rs: we never search \$PATH or exec, we print the subject's message."
    EXPECTED=$'Command \'something\' not found\nCommand \'something\' not found'
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" "$COMMANDS")"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

E02() {
    QUESTION="Ctrl+D (end of input) exits the shell gracefully"
    COMMANDS="(press Ctrl+D at an empty prompt)"
    ANSWER="read(2) returns 0 bytes at end of input: we print a newline and leave the loop, exit code 0."
    EXPECTED="shell exits with code 0"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(pty_session "$dir" 'echo before' '\n' '\x04' | hide_sandbox "$dir")"
    pass_if '[[ "$ACTUAL" == *"before"* && "$ACTUAL" == *"exited with code 0"* ]]'
}

E03() {
    QUESTION="Quotes and escapes give the same words as bash"
    COMMANDS=$'echo "a  b"   c\necho \'single $HOME "x"\'\necho a\\ b "" end\necho "esc \\" \\\\ ok"\necho -n no-newline\necho'
    ANSWER="parser.rs handles single quotes (literal), double quotes (keeps spaces, \\\" and \\\\ escapes) and backslash escapes; '\"\"' is an empty word."
    [ "$MODE" = show ] && { EXPECTED="same as bash"; return; }
    compare_with_bash
}

E04() {
    QUESTION="Error messages match coreutils (missing files, bad options, directories)"
    COMMANDS=$'cat nope\ncd nope\nls nope\nmkdir docs\nrm docs\ncp docs x\nls -z\ncd README.md'
    ANSWER="Errors come from errno through strerror(3) (builtins::error_message), formatted like coreutils: 'cat: nope: No such file or directory'."
    [ "$MODE" = show ] && { EXPECTED="same messages as bash/coreutils (prefix 'bash: line N:' removed)"; return; }
    local ours theirs
    ours="$(new_sandbox)"
    theirs="$(new_sandbox)"
    ACTUAL="$(run_ours "$ours" "$COMMANDS")"
    # GNU's extra hint line for bad options is not part of the message.
    EXPECTED="$(run_bash "$theirs" "$COMMANDS" | grep -v "^Try 'ls --help'")"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

E05() {
    QUESTION="cp and mv edge cases (into a dir, rename, same file, into itself)"
    COMMANDS=$'cp README.md docs\ncp README.md copy.md\ncp README.md README.md\nmv copy.md moved.md\nmv docs docs/notes\nls docs moved.md'
    ANSWER="Copying a file onto itself is refused (it would truncate it); moving a directory into itself is refused; everything else matches GNU."
    [ "$MODE" = show ] && { EXPECTED="same as bash/coreutils"; return; }
    compare_with_bash
}

E06() {
    QUESTION="mkdir -p, rm of files/dirs/symlinks, rm -r refuses . and .."
    COMMANDS=$'mkdir -p a/b/c\nls a/b\nrm readme_link\nls README.md\nrm -r a\nrm -r .\nls a'
    ANSWER="mkdir -p uses create_dir_all; rm removes a symlink itself (lstat), never its target; rm -r refuses '.', '..' and '/' like GNU."
    [ "$MODE" = show ] && { EXPECTED="same as bash/coreutils"; return; }
    local ours theirs
    ours="$(new_sandbox)"
    theirs="$(new_sandbox)"
    ACTUAL="$(run_ours "$ours" "$COMMANDS")"
    EXPECTED="$(run_bash "$theirs" "$COMMANDS")"
    # Only the wording of the '.' refusal differs from GNU.
    EXPECTED="${EXPECTED//rm: refusing to remove \'.\' or \'..\' directory: skipping \'.\'/rm: refusing to remove \'.\', \'..\' or \'/\': skipping \'.\'}"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

E07() {
    QUESTION="cat with no file reads stdin"
    COMMANDS=$'cat\nline one\nline two'
    ANSWER="With no argument cat copies stdin to stdout until end of input (here the rest of the piped input)."
    [ "$MODE" = show ] && { EXPECTED=$'line one\nline two'; return; }
    compare_with_bash
}

E08() {
    QUESTION="Invalid input never crashes the shell"
    COMMANDS=$'echo "unclosed\n\n   \n;;\nls -l /dev/null\necho still alive'
    ANSWER="Tokenizer errors are reported and the loop continues; empty lines and empty ';' parts are skipped."
    EXPECTED=$'0-shell: unclosed double quote\ncrw-rw-rw- 1 root root 1, 3 <date> /dev/null\nstill alive'
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" "$COMMANDS" | sed -E 's/[A-Z][a-z]{2} [ 0-9]{2} [0-9:]{4,5} \/dev\/null/<date> \/dev\/null/')"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

# Bonus questions.
B01() {
    QUESTION="+ Ctrl+C handled gracefully?"
    COMMANDS="Ctrl+C at the prompt, while typing, and while 'cat' waits for input"
    ANSWER="A SIGINT handler (input.rs, sigaction without SA_RESTART) only sets a flag. read(2) returns EINTR, so the half-typed line is dropped and a fresh prompt appears; 'cat' stops. The shell itself never dies."
    EXPECTED="fresh prompt after each ^C, shell still running"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(pty_session "$dir" '\x03' 'echo half' '\x03' 'cat\n' 'typed\n' '\x03' 'echo alive\n' | hide_sandbox "$dir")"
    pass_if '[[ "$ACTUAL" == *"alive"* && "$ACTUAL" == *"still running"* && "$ACTUAL" != *"half"$'"'"'\n'"'"'* ]]'
}

B02() {
    QUESTION="+ Auto-completion?"
    COMMANDS="-"
    ANSWER="Not implemented: it needs raw terminal mode (termios) and a line editor; we kept canonical mode."
    EXPECTED="-"; ACTUAL="not implemented"; STATUS=INFO
}

B03() {
    QUESTION="+ Command history?"
    COMMANDS="-"
    ANSWER="Not implemented (same reason as auto-completion: arrow keys need raw mode)."
    EXPECTED="-"; ACTUAL="not implemented"; STATUS=INFO
}

B04() {
    QUESTION="+ Command chaining with ';'?"
    COMMANDS='mkdir chain; cd chain ; pwd;echo "a;b"; cd ..'
    ANSWER="parser::split_commands splits on ';' outside quotes, then each part is tokenized and run in order."
    [ "$MODE" = show ] && { EXPECTED=$'<sandbox>/work/chain\na;b'; return; }
    compare_with_bash
}

B05() {
    QUESTION="+ Piping?"
    COMMANDS="-"
    ANSWER="Not implemented: the subject only requires basic syntax (no |)."
    EXPECTED="-"; ACTUAL="not implemented"; STATUS=INFO
}

B06() {
    QUESTION="+ Colors for errors or directories?"
    COMMANDS="ls in a terminal"
    ANSWER="On a terminal (isatty) ls colors directories blue, symlinks cyan and executables green; when piped it prints plain text. The prompt is blue too."
    EXPECTED="ANSI color codes around docs, docs_link, run.sh"
    [ "$MODE" = show ] && return
    local dir raw
    dir="$(new_sandbox)"
    raw="$(cd "$dir/work" && HOME="$dir/home" python3 -c '
import os, pty, sys, time, select
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], [sys.argv[1]])
time.sleep(0.3); os.write(fd, b"ls\nexit\n"); out = b""
end = time.time() + 1
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try: out += os.read(fd, 4096)
        except OSError: break
print(repr(out.decode()))' "$SHELL_BIN")"
    ACTUAL="$(printf '%s' "$raw" | grep -oE '\\x1b\[1;3[2-6]m[^\\]+' | grep -v / |
        sed 's/\\x1b\[1;34m/blue:/; s/\\x1b\[1;36m/cyan:/; s/\\x1b\[1;32m/green:/' | tr '\n' ' ')"
    pass_if '[[ "$raw" == *"\x1b[1;34mdocs"* ]]'
}

B07() {
    QUESTION="+ Redirection?"
    COMMANDS="-"
    ANSWER="Not implemented: the subject only requires basic syntax (no > or <)."
    EXPECTED="-"; ACTUAL="not implemented"; STATUS=INFO
}

B08() {
    QUESTION="+ Current directory in the prompt?"
    COMMANDS=$'cd docs\n(look at the prompt)'
    ANSWER="main.rs::prompt() prints the cwd in blue, with \$HOME shortened to ~ (e.g. ~/projects/0-shell \$)."
    EXPECTED="prompt shows .../work/docs \$"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(cd "$dir/work" && printf 'cd docs\n' | HOME="$dir/home" "$SHELL_BIN" 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g' | hide_sandbox "$dir")"
    pass_if '[[ "$ACTUAL" == *"<sandbox>/work/docs \$ "* ]]'
}

B09() {
    QUESTION="+ Other features or commands?"
    COMMANDS=$'echo -n x; echo\ncd ~\npwd\nexit 3'
    ANSWER="Extras: help, mkdir -p, echo -n, exit <code>, ~ expansion in cd, ls colors and columns, ';' chaining, Ctrl+C, a ZERO_SHELL_DEBUG trace."
    EXPECTED=$'x\n<sandbox>/home [exit code 3]'
    [ "$MODE" = show ] && return
    local dir code
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" "$COMMANDS" | hide_sandbox "$dir")"
    (cd "$dir/work" && printf 'exit 3\n' | "$SHELL_BIN" >/dev/null 2>&1)
    code=$?
    ACTUAL="$ACTUAL [exit code $code]"
    pass_if '[ "$ACTUAL" = "$EXPECTED" ]'
}

B10() {
    QUESTION="+ Custom help command?"
    COMMANDS='help'
    ANSWER="'help' prints every builtin with its options (builtins/mod.rs)."
    EXPECTED="the list of built-in commands"
    [ "$MODE" = show ] && return
    local dir
    dir="$(new_sandbox)"
    ACTUAL="$(run_ours "$dir" help | head -4)"
    pass_if '[[ "$ACTUAL" == *"Built-in commands"* ]]'
}

B11() {
    QUESTION="+ Environment variables?"
    COMMANDS="-"
    ANSWER="Partly: \$HOME is used by cd and the prompt, but \$VAR expansion in arguments is not implemented."
    EXPECTED="-"; ACTUAL="not implemented"; STATUS=INFO
}

# ------------------------------------------------------------------- main

run_scenario() {
    QUESTION="" COMMANDS="" EXPECTED="" ACTUAL="" STATUS="" ANSWER=""
    ID="$1"
    "$1"
}

print_result() {
    local color="$GREEN"
    [ "$STATUS" = FAIL ] && color="$RED"
    [ "$STATUS" = INFO ] && color="$YELLOW"
    printf '%s[%s]%s %s%s%s %s\n' "$color" "$STATUS" "$RESET" "$BLUE" "$ID" "$RESET" "$QUESTION"
    if [ "$STATUS" != INFO ]; then
        printf '%s  commands:%s\n' "$DIM" "$RESET"
        printf '%s\n' "$COMMANDS" | sed 's/^/      /'
        printf '%s  expected:%s\n' "$DIM" "$RESET"
        printf '%s\n' "$EXPECTED" | sed 's/^/      /'
        printf '%s  actual:%s\n' "$DIM" "$RESET"
        printf '%s\n' "$ACTUAL" | sed 's/^/      /'
    fi
    echo
}

print_markdown() {
    printf '### %s: %s\n\n' "$ID" "$QUESTION"
    printf -- '- **Result:** %s\n' "$( [ "$STATUS" = INFO ] && echo 'not implemented (bonus)' || echo "$STATUS")"
    printf -- '- **How to answer the auditor:** %s\n\n' "$ANSWER"
    if [ "$STATUS" != INFO ]; then
        printf 'Commands typed:\n\n```text\n%s\n```\n\nExpected:\n\n```text\n%s\n```\n\nActual (0-shell):\n\n```text\n%s\n```\n\n' \
            "$COMMANDS" "$EXPECTED" "$ACTUAL"
    fi
}

main() {
    local only="" format=text build=0 show=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --only) only="$2"; shift ;;
            --show) show="$2"; shift ;;
            --list) for id in "${SCENARIOS[@]}"; do MODE=show; run_scenario "$id"; printf '%s\t%s\n' "$id" "$QUESTION"; done; return 0 ;;
            --markdown) format=markdown ;;
            --build) build=1 ;;
            -h|--help) sed -n '2,18p' "$0"; return 0 ;;
            *) echo "unknown option: $1" >&2; return 2 ;;
        esac
        shift
    done

    if [ -n "$show" ]; then
        MODE=show
        run_scenario "$show"
        printf 'Question:\n  %s\n\nType in 0-shell:\n%s\n\nExpected:\n%s\n\nAnswer to give:\n  %s\n' \
            "$QUESTION" "$(printf '%s\n' "$COMMANDS" | sed 's/^/  /')" \
            "$(printf '%s\n' "$EXPECTED" | sed 's/^/  /')" "$ANSWER"
        return 0
    fi

    if [ "$build" = 1 ]; then
        (cd "$REPO" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release -q) || return 1
    fi
    if [ ! -x "$SHELL_BIN" ]; then
        echo "0-shell binary not found at $SHELL_BIN (run with --build)" >&2
        return 1
    fi

    SANDBOX_ROOT="$(mktemp -d /tmp/0shell-audit.XXXXXX)"
    local pass=0 fail=0 info=0 failed=()
    MODE=run
    [ "$format" = text ] && printf '%s0-shell audit%s  binary: %s  bash: %s  ls: %s  LANG=%s\n\n' \
        "$BLUE" "$RESET" "$SHELL_BIN" "${BASH_VERSION%%(*}" "$(ls --version | head -1)" "$LANG"
    for id in "${SCENARIOS[@]}"; do
        [ -n "$only" ] && [ "$id" != "$only" ] && continue
        run_scenario "$id"
        case "$STATUS" in
            PASS) pass=$((pass + 1)) ;;
            FAIL) fail=$((fail + 1)); failed+=("$id") ;;
            *) info=$((info + 1)) ;;
        esac
        if [ "$format" = markdown ]; then print_markdown; else print_result; fi
    done

    if [ "$format" = text ]; then
        printf '%sSUMMARY%s  %sPASS %d%s  %sFAIL %d%s  %snot implemented (bonus) %d%s\n' \
            "$BLUE" "$RESET" "$GREEN" "$pass" "$RESET" "$RED" "$fail" "$RESET" "$YELLOW" "$info" "$RESET"
        [ "$fail" -gt 0 ] && printf 'failed: %s\n' "${failed[*]}"
    else
        printf '<!-- summary: PASS %d, FAIL %d, not implemented %d -->\n' "$pass" "$fail" "$info"
    fi
    [ "$fail" -eq 0 ]
}

main "$@"
