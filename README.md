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

- `Ctrl+C` never kills the shell
- Command chaining with `;`
- The prompt shows the current directory (with `$HOME` shortened to `~`)
- Colorized `ls` output (directories, symlinks, executables) on a terminal
- `mkdir -p`, `echo -n`, `exit <code>`, tilde expansion for `cd`
- A `help` command documenting everything

## Design

```
src/
├── main.rs          the read-eval loop, prompt and Ctrl+C handling
├── parser.rs        quote-aware tokenizer + `;` splitting (unit tested)
└── builtins/        one module per command
```

`ls -l` renders the full long format: permission string (including
setuid/setgid/sticky), link count, owner and group names (via
`getpwuid`/`getgrgid`), size or device major/minor numbers, and the
mtime formatted like coreutils (`Feb  5 09:21`, year for old files).

Run the tests with `cargo test`.
