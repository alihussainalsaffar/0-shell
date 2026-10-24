mod cat;
mod cd;
mod cp;
mod echo;
mod ls;
mod mkdir;
mod mv;
mod pwd;
mod rm;

use std::ffi::CStr;
use std::io;

/// Dispatch a parsed command line to the matching builtin.
pub fn run(args: &[String]) {
    let name = args[0].as_str();
    let rest = &args[1..];
    trace(args);
    match name {
        "echo" => echo::run(rest),
        "cd" => cd::run(rest),
        "pwd" => pwd::run(rest),
        "ls" => ls::run(rest),
        "cat" => cat::run(rest),
        "mkdir" => mkdir::run(rest),
        "cp" => cp::run(rest),
        "rm" => rm::run(rest),
        "mv" => mv::run(rest),
        "exit" => exit(rest),
        "help" => help(),
        _ => println!("Command '{name}' not found"),
    }
}

/// Debug aid, off by default: with ZERO_SHELL_DEBUG=1 (or true) print the
/// parsed words and the function that handles them, on stderr only.
fn trace(args: &[String]) {
    let enabled = std::env::var("ZERO_SHELL_DEBUG")
        .map(|value| value == "1" || value.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    if !enabled {
        return;
    }
    let handler = match args[0].as_str() {
        name @ ("echo" | "cd" | "pwd" | "ls" | "cat" | "mkdir" | "cp" | "rm" | "mv") => {
            format!("src/builtins/{name}.rs::run")
        }
        "exit" => "src/builtins/mod.rs::exit".to_string(),
        "help" => "src/builtins/mod.rs::help".to_string(),
        _ => "not found (src/builtins/mod.rs::run)".to_string(),
    };
    eprintln!("\x1b[2m[debug] tokens={args:?} -> {handler}\x1b[0m");
}

/// Bonus: a small built-in manual.
fn help() {
    println!(
        "0-shell — a minimalist Unix shell written in Rust

Built-in commands:
  echo [-n] [text...]        print text
  cd [dir]                   change directory (defaults to $HOME, supports ~)
  pwd                        print the working directory
  ls [-l] [-a] [-F] [path]   list a directory
  cat [files...]             print file contents (stdin when no file)
  cp <src...> <dest>         copy files
  mv <src...> <dest>         move / rename files and directories
  rm [-r] <paths...>         remove files (-r for directories)
  mkdir [-p] <dirs...>       create directories
  help                       this message
  exit [code]                leave the shell

Several commands can be chained with ';'. Ctrl+D exits, Ctrl+C cancels the line."
    );
}

fn exit(args: &[String]) {
    let code = args
        .first()
        .and_then(|arg| arg.parse::<i32>().ok())
        .unwrap_or(0);
    std::process::exit(code);
}

/// Human readable message for an I/O error, like perror(3) would give.
pub fn error_message(error: &io::Error) -> String {
    match error.raw_os_error() {
        Some(code) => unsafe { CStr::from_ptr(libc::strerror(code)) }
            .to_string_lossy()
            .into_owned(),
        None => error.to_string(),
    }
}
