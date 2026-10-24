#!/usr/bin/env bash
# Linux side of the Windows launcher (tools/0shell-menu.ps1). Every action
# the menu runs inside WSL goes through here, so the PowerShell side never
# has to quote shell code. Run from the repository root:
#
#   bash tools/wsl.sh probe                  dependency report (key|value)
#   bash tools/wsl.sh setup [user]           install deps (run as root)
#   bash tools/wsl.sh build [release|debug]
#   bash tools/wsl.sh clean | test | clippy | fmt
#   bash tools/wsl.sh audit [audit-run.sh options]
#   bash tools/wsl.sh sandbox [reset]        create ~/0shell-demo
#   bash tools/wsl.sh listing                GNU ls -laF of the sandbox
#   bash tools/wsl.sh shell [release|debug] [trace]
#   bash tools/wsl.sh bash                   real bash in the same sandbox

set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/0shell-target}"
SANDBOX="$HOME/0shell-demo"
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

cargo_in_repo() { (cd "$REPO" && cargo "$@"); }

version_of() { "$@" 2>/dev/null | head -1; }

probe() {
    echo "distro|$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")"
    echo "user|$(id -un)"
    echo "gcc|$(version_of gcc --version)"
    echo "make|$(version_of make --version)"
    echo "curl|$(version_of curl --version | cut -d' ' -f1-2)"
    echo "rustup|$(version_of rustup --version)"
    echo "cargo|$(version_of cargo --version)"
    echo "rustc|$(version_of rustc --version)"
    echo "clippy|$(version_of cargo clippy --version)"
    echo "rustfmt|$(version_of rustfmt --version)"
    echo "python3|$(version_of python3 --version)"
    echo "bash|$(version_of bash --version | sed 's/ (.*//')"
    local gnu_ls=""
    if [ -x "$HOME/gnubin/ls" ]; then
        gnu_ls="$(version_of "$HOME/gnubin/ls" --version)"
    elif ls --version 2>/dev/null | head -1 | grep -q GNU; then
        gnu_ls="$(version_of ls --version)"
    fi
    echo "gnu_coreutils|$gnu_ls"
    echo "locale_en_US|$(locale -a 2>/dev/null | grep -qi '^en_US\.utf-\?8$' && echo en_US.UTF-8)"
    echo "binary_release|$( [ -x "$CARGO_TARGET_DIR/release/0-shell" ] && echo "$CARGO_TARGET_DIR/release/0-shell")"
    echo "binary_debug|$( [ -x "$CARGO_TARGET_DIR/debug/0-shell" ] && echo "$CARGO_TARGET_DIR/debug/0-shell")"
    echo "sandbox|$( [ -d "$SANDBOX" ] && echo "$SANDBOX")"
}

# Idempotent: apt packages, en_US locale, rustup + clippy/rustfmt for the
# user, and ~/gnubin with GNU coreutils (Ubuntu 25.10+ defaults to uutils).
setup() {
    local user="${1:-${SUDO_USER:-$(id -un)}}"
    local sudo=""
    [ "$(id -u)" -ne 0 ] && sudo="sudo"
    export DEBIAN_FRONTEND=noninteractive
    echo "== apt packages: build-essential curl ca-certificates python3 locales"
    $sudo apt-get update -qq
    $sudo apt-get install -y -qq build-essential curl ca-certificates python3 locales >/dev/null
    if apt-cache show gnu-coreutils >/dev/null 2>&1; then
        $sudo apt-get install -y -qq gnu-coreutils >/dev/null
    fi
    echo "== locale en_US.UTF-8"
    $sudo locale-gen en_US.UTF-8 >/dev/null
    local as_user=(bash -c)
    if [ "$(id -un)" != "$user" ]; then
        as_user=(su - "$user" -c)
    fi
    echo "== rustup / cargo / clippy / rustfmt for $user"
    "${as_user[@]}" '[ -x "$HOME/.cargo/bin/cargo" ] || curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal -c clippy,rustfmt >/dev/null 2>&1; . "$HOME/.cargo/env"; rustup component add clippy rustfmt >/dev/null 2>&1; cargo --version'
    echo "== ~/gnubin (GNU coreutils for comparisons)"
    "${as_user[@]}" 'if ls /usr/bin/gnuls >/dev/null 2>&1; then mkdir -p "$HOME/gnubin"; for f in /usr/bin/gnu*; do n="${f#/usr/bin/gnu}"; [ -n "$n" ] && ln -sf "$f" "$HOME/gnubin/$n"; done; "$HOME/gnubin/ls" --version | head -1; else ls --version | head -1; fi'
    echo "== done"
}

# A demo folder where 'ls -laF' shows every file type.
make_sandbox() {
    if [ "${1:-}" = reset ]; then
        chmod -R u+w "$SANDBOX" 2>/dev/null
        rm -rf "$SANDBOX"
    fi
    [ -d "$SANDBOX" ] && return 0
    mkdir -p "$SANDBOX"/{docs/guides/deep,src/builtins,scripts,empty_dir,.config}
    cd "$SANDBOX" || return 1
    printf '# Demo sandbox\n\nA folder for trying 0-shell next to real bash.\n' > README.md
    printf 'buy milk\nfinish the 0-shell audit\n' > notes.txt
    printf 'Hello There\n' > hello.txt
    printf 'nested file\n' > docs/guides/deep/file.txt
    printf '# Guide\n' > docs/guide.md
    printf 'fn main() {\n    println!("hi");\n}\n' > src/main.rs
    printf '// echo builtin\n' > src/builtins/echo.rs
    printf '#!/bin/sh\necho "I am executable"\n' > scripts/run.sh
    chmod 755 scripts/run.sh
    printf '#!/bin/sh\n' > setuid_tool
    chmod 4755 setuid_tool
    mkdir -p shared && chmod 1777 shared
    printf 'secret\n' > private.key && chmod 600 private.key
    : > .hidden
    printf 'theme=dark\n' > .config/settings
    ln -s docs link_to_docs
    ln -s README.md link_to_readme
    ln -s does_not_exist broken_link
    mkfifo pipe
    head -c 1048576 /dev/zero > big.bin
    printf 'from 2019\n' > old_file.txt
    touch -d '2019-03-14 15:09' old_file.txt
    echo "sandbox ready: $SANDBOX"
}

run_shell() {
    local profile="${1:-release}" trace="${2:-}"
    local bin="$CARGO_TARGET_DIR/$profile/0-shell"
    if [ ! -x "$bin" ]; then
        echo "$bin not found: building ($profile) first"
        build "$profile" || return 1
    fi
    make_sandbox >/dev/null
    cd "$SANDBOX" || return 1
    if [ "$profile" = debug ]; then
        export RUST_BACKTRACE=full
    fi
    if [ "$trace" = trace ]; then
        export ZERO_SHELL_DEBUG=1
    else
        unset ZERO_SHELL_DEBUG
    fi
    printf '\e[2m0-shell (%s build) in %s%s. Ctrl+D or exit to leave.\e[0m\n' \
        "$profile" "$SANDBOX" "$([ "$trace" = trace ] && echo ', ZERO_SHELL_DEBUG on')"
    "$bin"
    echo "0-shell exited with code $?"
}

run_bash() {
    make_sandbox >/dev/null
    cd "$SANDBOX" || return 1
    [ -d "$HOME/gnubin" ] && export PATH="$HOME/gnubin:$PATH"
    locale -a 2>/dev/null | grep -qi '^en_US\.utf-\?8$' && export LANG=en_US.UTF-8
    printf '\e[2mReal bash (%s) in %s, for comparing with 0-shell.\e[0m\n' "$(ls --version | head -1)" "$SANDBOX"
    PS1='\[\e[1;33m\]bash\[\e[0m\] \w $ ' exec bash --norc --noprofile -i
}

build() {
    if [ "${1:-release}" = debug ]; then
        cargo_in_repo build
    else
        cargo_in_repo build --release
    fi
}

case "${1:-}" in
    probe) probe ;;
    setup) shift; setup "$@" ;;
    build) shift; build "$@" ;;
    clean) cargo_in_repo clean && echo "cleaned $CARGO_TARGET_DIR" ;;
    test) cargo_in_repo test ;;
    clippy) cargo_in_repo clippy -- -D warnings && echo "clippy: no warnings" ;;
    fmt) cargo_in_repo fmt --check && echo "rustfmt: all files formatted" ;;
    audit)
        shift
        case "${1:-}" in --list|--show) ;; *) build release >/dev/null 2>&1 ;; esac
        exec bash "$REPO/tools/audit-run.sh" "$@" ;;
    sandbox) shift; make_sandbox "$@" ;;
    listing)
        make_sandbox >/dev/null
        cd "$SANDBOX" && PATH="$HOME/gnubin:$PATH" LANG=en_US.UTF-8 ls -laF ;;
    shell) shift; run_shell "$@" ;;
    bash) run_bash ;;
    *) sed -n '2,15p' "$0"; exit 2 ;;
esac
