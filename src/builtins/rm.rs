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
            if recursive && is_dot_or_root(path_str) {
                // Same safety net as GNU rm: never wipe the cwd, its parent or /.
                eprintln!("rm: refusing to remove '.', '..' or '/': skipping '{path_str}'");
                continue;
            } else if recursive {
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

/// `.`, `..`, `dir/.`, `dir/..` or `/` (checked on the raw text, because
/// `Path` silently drops a trailing `.`).
fn is_dot_or_root(path: &str) -> bool {
    let trimmed = path.trim_end_matches('/');
    let last = trimmed.rsplit('/').next().unwrap_or("");
    trimmed.is_empty() || last == "." || last == ".."
}

#[cfg(test)]
mod tests {
    use super::is_dot_or_root;

    #[test]
    fn refuses_dot_dotdot_and_root() {
        for path in [".", "..", "./", "a/.", "a/..", "/", "//"] {
            assert!(is_dot_or_root(path), "{path}");
        }
    }

    #[test]
    fn allows_normal_names() {
        for path in ["a", "a/b", ".hidden", "..x", "dir/"] {
            assert!(!is_dot_or_root(path), "{path}");
        }
    }
}
