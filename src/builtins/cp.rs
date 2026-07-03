use std::fs;
use std::path::{Path, PathBuf};

use super::error_message;

/// `cp <sources...> <dest>` — copy files. With several sources the
/// destination must be a directory.
pub fn run(args: &[String]) {
    if args.len() < 2 {
        eprintln!("cp: missing file operand");
        return;
    }

    let (sources, dest) = args.split_at(args.len() - 1);
    let dest = Path::new(&dest[0]);

    if sources.len() > 1 && !dest.is_dir() {
        eprintln!("cp: target '{}' is not a directory", dest.display());
        return;
    }

    for source in sources {
        copy_one(Path::new(source), dest);
    }
}

fn copy_one(source: &Path, dest: &Path) {
    if source.is_dir() {
        eprintln!(
            "cp: -r not specified; omitting directory '{}'",
            source.display()
        );
        return;
    }

    let target: PathBuf = if dest.is_dir() {
        match source.file_name() {
            Some(name) => dest.join(name),
            None => {
                eprintln!("cp: invalid source '{}'", source.display());
                return;
            }
        }
    } else {
        dest.to_path_buf()
    };

    if let Err(error) = fs::copy(source, &target) {
        eprintln!(
            "cp: cannot copy '{}' to '{}': {}",
            source.display(),
            target.display(),
            error_message(&error)
        );
    }
}
