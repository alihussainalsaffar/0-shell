use std::env;
use std::path::PathBuf;

use super::error_message;

/// `cd [dir]` — change the working directory, defaulting to $HOME.
pub fn run(args: &[String]) {
    if args.len() > 1 {
        eprintln!("cd: too many arguments");
        return;
    }

    let target = match args.first() {
        Some(dir) => expand_tilde(dir),
        None => match home_dir() {
            Some(home) => home,
            None => {
                eprintln!("cd: HOME not set");
                return;
            }
        },
    };

    if let Err(error) = env::set_current_dir(&target) {
        eprintln!("cd: {}: {}", target.display(), error_message(&error));
    }
}

fn home_dir() -> Option<PathBuf> {
    env::var_os("HOME").map(PathBuf::from)
}

fn expand_tilde(dir: &str) -> PathBuf {
    if dir == "~" {
        return home_dir().unwrap_or_else(|| PathBuf::from("~"));
    }
    if let Some(rest) = dir.strip_prefix("~/") {
        if let Some(home) = home_dir() {
            return home.join(rest);
        }
    }
    PathBuf::from(dir)
}
