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
        _ => println!("Command '{name}' not found"),
    }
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
