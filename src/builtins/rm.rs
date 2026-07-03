use std::fs;
use std::path::Path;

use super::error_message;

/// `rm [-r] <paths...>` — remove files, and directories with -r.
pub fn run(args: &[String]) {
    let mut args = args;
    let mut recursive = false;
    if matches!(args.first().map(String::as_str), Some("-r" | "-R")) {
        recursive = true;
        args = &args[1..];
    }

    if args.is_empty() {
        eprintln!("rm: missing operand");
        return;
    }

    for path_str in args {
        let path = Path::new(path_str);
        // Use the symlink itself, not what it points to.
        let is_dir = path.symlink_metadata().map(|m| m.is_dir()).unwrap_or(false);

        let result = if is_dir {
            if recursive {
                fs::remove_dir_all(path)
            } else {
                eprintln!("rm: cannot remove '{path_str}': Is a directory");
                continue;
            }
        } else {
            fs::remove_file(path)
        };

        if let Err(error) = result {
            eprintln!("rm: cannot remove '{path_str}': {}", error_message(&error));
        }
    }
}
