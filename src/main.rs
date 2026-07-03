mod builtins;
mod parser;

use std::io::{self, Write};

fn main() {
    let stdin = io::stdin();
    loop {
        print!("$ ");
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

fn run_line(line: &str) {
    let args = match parser::tokenize(line) {
        Ok(args) => args,
        Err(error) => {
            eprintln!("0-shell: {error}");
            return;
        }
    };
    if args.is_empty() {
        return;
    }
    builtins::run(&args);
}
