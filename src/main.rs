mod builtins;
mod input;
mod parser;

use std::env;
use std::io::{self, Write};

use input::Line;

fn main() {
    // Bonus: Ctrl+C must not kill the shell, only the prompt line.
    input::handle_sigint();
    // A closed stdout (e.g. `0-shell | head`) ends us quietly, like any Unix
    // tool, instead of panicking on EPIPE in println!.
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_DFL);
    }

    loop {
        print!("{}", prompt());
        io::stdout().flush().ok();

        match input::read_line() {
            // Ctrl+D / end of input: leave like a real shell does.
            Ok(Line::Eof) => {
                println!();
                break;
            }
            // Ctrl+C: drop the line and show a fresh prompt, like bash.
            Ok(Line::Interrupted) => println!(),
            Ok(Line::Text(line)) => run_line(&line),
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
