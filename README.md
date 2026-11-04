# 0-shell

A minimalist Unix-like shell written in Rust. Every command is implemented
from scratch on top of `std` and the `libc` crate — no external binaries are
ever spawned.

## Build & run

```console
$ cargo build --release
$ ./target/release/0-shell
~/projects/0-shell $ echo "Hello There"
Hello There
~/projects/0-shell $ exit
```

> The shell targets Linux (or WSL). `ls -l` relies on Unix metadata
> (permissions, owners, groups) that does not exist on Windows.

## Built-in commands

| Command | Notes |
| ------- | ----- |
| `echo [-n] [text...]` | print text |
| `cd [dir]` | defaults to `$HOME`, understands `~` |
| `pwd` | print working directory |
| `ls [-l] [-a] [-F] [paths...]` | flags can be combined (`ls -laF`) |
| `cat [files...]` | reads stdin when no file is given |
| `cp <src...> <dest>` | copy files into a file or directory |
| `mv <src...> <dest>` | rename, falls back to copy+delete across devices |
| `rm [-r] <paths...>` | `-r` removes directories recursively |
| `mkdir [-p] <dirs...>` | `-p` creates missing parents |
| `help` | built-in manual |
| `exit [code]` | quit the shell |

Unknown input prints `Command '<name>' not found`. `Ctrl+D` exits the shell.

## Bonus features

- `Ctrl+C` never kills the shell: it drops the current line and shows a
  fresh prompt, and stops a `cat` that is reading stdin
- Command chaining with `;`
- The prompt shows the current directory (with `$HOME` shortened to `~`)
- Colorized `ls` output (directories, symlinks, executables) on a terminal,
  in columns sized to the terminal like GNU `ls`
- `mkdir -p`, `echo -n`, `exit <code>`, tilde expansion for `cd`
- A `help` command documenting everything
- `ZERO_SHELL_DEBUG=1` prints, on stderr, the parsed words of each command
  and the function that runs it (off by default)

## Design

```
src/
├── main.rs          the read-eval loop, prompt, Ctrl+D, SIGPIPE
├── input.rs         SIGINT handler + read(2) on stdin (Ctrl+C interrupts a read)
├── parser.rs        quote-aware tokenizer + `;` splitting (unit tested)
└── builtins/        one module per command, dispatch + errors in mod.rs
docs/
├── SUBJECT.md       the official subject
├── AUDIT.md         the official audit questions
└── AUDIT_CHECKLIST.md  every audit question: commands, expected, actual, PASS/FAIL
tools/
├── audit-run.sh     automatic audit against real bash + GNU coreutils
├── wsl.sh           Linux side of the Windows launcher
└── 0shell-menu.ps1  the Windows control panel (start-0shell.bat)
```

`ls -l` renders the full long format: permission string (including
setuid/setgid/sticky), link count, owner and group names (via
`getpwuid`/`getgrgid`), size or device major/minor numbers, and the
mtime formatted like coreutils (`Feb  5 09:21`, year for old files).
Errors come from `errno` through `strerror(3)`, worded like coreutils.

## Testing

```console
$ cargo test                    # unit tests: parser, ls layout/sort, rm safety
$ cargo clippy -- -D warnings
$ cargo fmt --check
$ tools/audit-run.sh --build    # every audit question, PASS/FAIL
```

`tools/audit-run.sh` feeds each audit scenario to 0-shell on stdin in a fresh
sandbox and, where the audit says "do the same in your terminal", runs the
same commands in real `bash` (GNU coreutils, `en_US.UTF-8`) and compares the
outputs. Ctrl+C, Ctrl+D and "runs only on Enter" are driven through a
pseudo-terminal (needs `python3`). `--list`, `--show <id>`, `--only <id>` and
`--markdown` are there too. Results: [docs/AUDIT_CHECKLIST.md](docs/AUDIT_CHECKLIST.md)
(33 PASS, 0 FAIL, 5 bonus features not implemented).

## Quick start on Windows

0-shell is Unix-only (it uses `std::os::unix` and `libc`), so on Windows it
is built and run inside WSL (Ubuntu). The launcher does all of that:

1. Double-click **`start-0shell.bat`** (or run it from a terminal).
2. **1** checks the dependencies (Windows + WSL) in a green/red table,
   **2** installs what is missing (WSL Ubuntu, build tools, Rust, GNU
   coreutils, the en_US locale, the Python packages of the video tools).
3. **3** opens `.env` (created from `.env.example`), **4** shows it with the
   secrets masked.
4. **5** builds, **8** opens 0-shell in a new window in a demo sandbox
   (`~/0shell-demo`: dirs, symlinks, a fifo, setuid/sticky, an executable, an
   old file), **9** opens real bash in the same folder for comparison.
5. **A** runs the automatic audit, **W** walks through every audit question.

The build runs in WSL with `CARGO_TARGET_DIR=~/0shell-target` (much faster
than building on `/mnt/c`).

### Menu options

| Key | Section | What it does |
| --- | ------- | ------------ |
| `1` | Setup | Check dependencies (Windows + WSL), green/red table |
| `2` | Setup | Install missing dependencies (idempotent; VLC optional) |
| `3` | Setup | Open `.env` in VS Code (created from `.env.example` if missing) |
| `4` | Setup | Show the config, tokens and keys masked |
| `5` / `6` | Build & run | `cargo build --release` / debug build, inside WSL |
| `7` | Build & run | `cargo clean` |
| `8` | Build & run | 0-shell in a new window, in the demo sandbox |
| `9` | Build & run | Real bash (GNU coreutils) side by side, same sandbox |
| `10` | Build & run | Rebuild + run |
| `11` | Build & run | Reset the demo sandbox and list it |
| `T` / `C` / `F` | Quality | `cargo test` / `cargo clippy -- -D warnings` / `cargo fmt --check` |
| `A` | Quality | Automatic audit, PASS/FAIL per question (full log in `target/menu/`) |
| `W` | Quality | Audit walkthrough: question, what to type, expected result, the answer to give, run it |
| `D` | Debug | Debug build + `RUST_BACKTRACE=full` in a new window |
| `Z` | Debug | Toggle `ZERO_SHELL_DEBUG` (tokens + handling function on stderr) |
| `P` | Present | README, subject, audit, checklist, project structure, `src/main.rs`, and 42 features opened in VS Code at the exact line (found by pattern) |
| `G` | Git | Status, pull, commit + push (uses `REPO_TOKEN` from `.env` if needed), open the repo page |
| `V` | Video | Bahraini explanation video: chapters, jump to `mm:ss` (VLC if installed, else an HTML5 player page) |
| `X` | Video | Play the full explanation video |
| `S` | Video | Auditor session video: chapters, jump to `mm:ss` |
| `N` | Video | Anime episode: chapters, jump to `mm:ss` |
| `0` / `Q` | Exit | Close the 0-shell windows and exit / just exit |

### Explanation videos

Three videos in Bahraini Arabic (Gemini TTS) live outside the repo, in the folder
set by `VIDEO_DIR` in `.env`:

- **V**: a 34-minute walkthrough (`out/0shell_bahraini.mp4`, voice Fenrir, 32
  chapters): the subject, the setup, a live demo of every command against real
  bash, the code file by file, the concepts the auditor may ask about, and
  every audit question.
- **S**: an 18-minute auditor session (`auditor/out/0shell_auditor_session.mp4`,
  11 chapters, a slow teaching pace): a dialogue between the student and the
  auditor over a real screen recording of this launcher, 0-shell next to bash,
  and VS Code opened from PRESENT on the lines being discussed. It shows what to
  open and in which order during the audit, and answers two common questions
  with live demos: why the builtins do not exist outside the shell, and why the
  parser does not use `split_whitespace`.
- **N**: a 20-minute anime episode (`anime/out/0shell_anime.mp4`, 16 scenes +
  opening and credits): Ali, Shel (a hermit crab whose shell is a terminal),
  Forkzilla (the villain who clones himself with fork/exec) and the Auditor tell
  the whole project as a story, with animated panels for the REPL, the subject
  rules, WSL, signals, `tokenize`, the dispatch, the cp/mv/rm traps, `ls -l`,
  and the real code and terminal output.

All of them open at a chapter or at a typed `mm:ss`.

For testing, the menu takes scripted input and never opens windows with
`-NoBrowser`:

```console
> start-0shell.bat -NoBrowser -Run 1,4,T,A,Q
```
