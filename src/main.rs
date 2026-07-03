mod builtins;
mod parser;

use std::env;
use std::io::{self, Write};

fn main() {
    // Bonus: Ctrl+C must not kill the shell, only the prompt line.
    unsafe {
        libc::signal(libc::SIGINT, libc::SIG_IGN);
    }

    let stdin = io::stdin();
    loop {
        print!("{}", prompt());
        io::stdout().flush().ok();

        let mut line = String::new();
        match stdin.read_line(&mut line) {
            // Ctrl+D / end of input: leave like a real shell does.
            Ok(0) => {
                println!();
                break;
            }
            Ok(_) => run_line(&line),
            Err(error) => {
                eprintln!("0-shell: {error}");
                break;
            }
        }
    }
}

/// Bonus: show the working directory in the prompt, with $HOME as `~`.
fn prompt() -> String {
    let cwd = env::current_dir()
        .map(|path| path.display().to_string())
        .unwrap_or_default();
    let home = env::var("HOME").unwrap_or_default();

    let shown = if !home.is_empty() && cwd.starts_with(&home) {
        format!("~{}", &cwd[home.len()..])
    } else {
        cwd
    };
    format!("\x1b[1;34m{shown}\x1b[0m $ ")
}

fn run_line(line: &str) {
    // Bonus: `;` runs several commands in sequence.
    for command in parser::split_commands(line) {
        let args = match parser::tokenize(&command) {
            Ok(args) => args,
            Err(error) => {
                eprintln!("0-shell: {error}");
                continue;
            }
        };
        if args.is_empty() {
            continue;
        }
        builtins::run(&args);
    }
}
