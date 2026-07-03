use std::fs;

use super::error_message;

/// `mkdir [-p] <dirs...>` — create directories (-p creates parents too).
pub fn run(args: &[String]) {
    let mut args = args;
    let mut parents = false;
    if args.first().map(String::as_str) == Some("-p") {
        parents = true;
        args = &args[1..];
    }

    if args.is_empty() {
        eprintln!("mkdir: missing operand");
        return;
    }

    for path in args {
        let result = if parents {
            fs::create_dir_all(path)
        } else {
            fs::create_dir(path)
        };
        if let Err(error) = result {
            eprintln!(
                "mkdir: cannot create directory '{path}': {}",
                error_message(&error)
            );
        }
    }
}
