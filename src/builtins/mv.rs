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

    if fs::rename(source, &target).is_ok() {
        return;
    }

    // rename(2) fails across filesystems; fall back to copy + delete.
    match copy_recursive(source, &target).and_then(|_| remove_recursive(source)) {
        Ok(()) => {}
        Err(error) => eprintln!(
            "mv: cannot move '{}' to '{}': {}",
            source.display(),
            target.display(),
            error_message(&error)
        ),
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
