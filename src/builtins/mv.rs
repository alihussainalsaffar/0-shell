use std::fs;
use std::path::{Path, PathBuf};

use super::error_message;

/// `mv <sources...> <dest>` — move (rename) files and directories.
pub fn run(args: &[String]) {
    if args.len() < 2 {
        eprintln!("mv: missing file operand");
        return;
    }

    let (sources, dest) = args.split_at(args.len() - 1);
    let dest = Path::new(&dest[0]);

    if sources.len() > 1 && !dest.is_dir() {
        eprintln!("mv: target '{}' is not a directory", dest.display());
        return;
    }

    for source in sources {
        move_one(Path::new(source), dest);
    }
}

fn move_one(source: &Path, dest: &Path) {
    let target: PathBuf = if dest.is_dir() {
        match source.file_name() {
            Some(name) => dest.join(name),
            None => {
                eprintln!("mv: invalid source '{}'", source.display());
                return;
            }
        }
    } else {
        dest.to_path_buf()
    };

    if source.is_dir() && inside(&target, source) {
        eprintln!(
            "mv: cannot move '{}' to a subdirectory of itself, '{}'",
            source.display(),
            target.display()
        );
        return;
    }

    let error = match fs::rename(source, &target) {
        Ok(()) => return,
        Err(error) => error,
    };

    // rename(2) fails across filesystems; only then fall back to copy +
    // delete. Any other error (missing source, non-empty target, ...) is real.
    let result = if error.raw_os_error() == Some(libc::EXDEV) {
        copy_recursive(source, &target).and_then(|_| remove_recursive(source))
    } else {
        Err(error)
    };
    match result {
        Ok(()) => {}
        Err(error) => eprintln!(
            "mv: cannot move '{}' to '{}': {}",
            source.display(),
            target.display(),
            error_message(&error)
        ),
    }
}

/// True when `target` would end up strictly inside the directory `dir`.
fn inside(target: &Path, dir: &Path) -> bool {
    let Ok(dir) = dir.canonicalize() else {
        return false;
    };
    // The target itself may not exist yet: resolve its parent instead.
    let parent = match target.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        _ => Path::new("."),
    };
    match (parent.canonicalize(), target.file_name()) {
        (Ok(parent), Some(name)) => {
            let target = parent.join(name);
            target != dir && target.starts_with(&dir)
        }
        _ => false,
    }
}

fn copy_recursive(source: &Path, target: &Path) -> std::io::Result<()> {
    if source.is_dir() {
        fs::create_dir_all(target)?;
        for entry in fs::read_dir(source)? {
            let entry = entry?;
            copy_recursive(&entry.path(), &target.join(entry.file_name()))?;
        }
        Ok(())
    } else {
        fs::copy(source, target).map(|_| ())
    }
}

fn remove_recursive(path: &Path) -> std::io::Result<()> {
    if path.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}
