use std::ffi::CStr;
use std::fs::{self, Metadata};
use std::os::unix::fs::{FileTypeExt, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use super::error_message;

const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
/// Six months in seconds: older files show the year instead of the time.
const SIX_MONTHS: i64 = 60 * 60 * 24 * 182;

#[derive(Default, Clone, Copy)]
struct Flags {
    long: bool,
    all: bool,
    classify: bool,
}

struct Entry {
    /// Name as displayed (file name only, or the path itself for arguments).
    name: String,
    path: PathBuf,
    metadata: Metadata,
}

/// `ls [-l] [-a] [-F] [paths...]`
pub fn run(args: &[String]) {
    let mut flags = Flags::default();
    let mut paths: Vec<&String> = Vec::new();

    for arg in args {
        if let Some(letters) = arg.strip_prefix('-') {
            if letters.is_empty() {
                paths.push(arg); // a bare "-" is a file name
                continue;
            }
            for letter in letters.chars() {
                match letter {
                    'l' => flags.long = true,
                    'a' => flags.all = true,
                    'F' => flags.classify = true,
                    other => {
                        eprintln!("ls: invalid option -- '{other}'");
                        return;
                    }
                }
            }
        } else {
            paths.push(arg);
        }
    }

    let current = String::from(".");
    if paths.is_empty() {
        paths.push(&current);
    }

    let show_headers = paths.len() > 1;
    let mut first = true;
    for path in paths {
        if !first {
            println!();
        }
        first = false;
        list_path(Path::new(path), flags, show_headers);
    }
}

fn list_path(path: &Path, flags: Flags, show_header: bool) {
    let metadata = match path.symlink_metadata() {
        Ok(metadata) => metadata,
        Err(error) => {
            eprintln!(
                "ls: cannot access '{}': {}",
                path.display(),
                error_message(&error)
            );
            return;
        }
    };

    // A file argument is printed directly, without listing a directory.
    if !metadata.is_dir() {
        let entry = Entry {
            name: path.display().to_string(),
            path: path.to_path_buf(),
            metadata,
        };
        print_entries(vec![entry], flags, false);
        return;
    }

    if show_header {
        println!("{}:", path.display());
    }

    let mut entries = Vec::new();
    if flags.all {
        for special in [".", ".."] {
            if let Ok(metadata) = path.join(special).symlink_metadata() {
                entries.push(Entry {
                    name: special.to_string(),
                    path: path.join(special),
                    metadata,
                });
            }
        }
    }

    let dir = match fs::read_dir(path) {
        Ok(dir) => dir,
        Err(error) => {
            eprintln!(
                "ls: cannot open directory '{}': {}",
                path.display(),
                error_message(&error)
            );
            return;
        }
    };

    for item in dir.flatten() {
        let name = item.file_name().to_string_lossy().into_owned();
        if !flags.all && name.starts_with('.') {
            continue;
        }
        if let Ok(metadata) = item.path().symlink_metadata() {
            entries.push(Entry {
                name,
                path: item.path(),
                metadata,
            });
        }
    }

    // Same order as ls: alphabetical, ignoring case and leading dots.
    entries.sort_by_key(|entry| sort_key(&entry.name));

    print_entries(entries, flags, true);
}

fn sort_key(name: &str) -> (String, String) {
    let stripped: String = name.trim_start_matches('.').to_lowercase();
    (stripped, name.to_string())
}

fn print_entries(entries: Vec<Entry>, flags: Flags, is_directory: bool) {
    if flags.long {
        if is_directory {
            let blocks: u64 = entries.iter().map(|e| e.metadata.blocks()).sum();
            println!("total {}", blocks / 2); // 512B blocks -> 1K blocks
        }
        print_long(&entries, flags);
    } else {
        let names: Vec<String> = entries
            .iter()
            .map(|entry| decorated_name(entry, flags))
            .collect();
        if !names.is_empty() {
            println!("{}", names.join("  "));
        }
    }
}

fn print_long(entries: &[Entry], flags: Flags) {
    // Right-align the numeric columns like the real ls does.
    let links_width = column_width(entries, |e| e.metadata.nlink().to_string());
    let user_width = column_width(entries, |e| user_name(e.metadata.uid()));
    let group_width = column_width(entries, |e| group_name(e.metadata.gid()));
    let size_width = column_width(entries, |e| size_field(&e.metadata));

    for entry in entries {
        let metadata = &entry.metadata;
        let mut line = format!(
            "{} {:>links_width$} {:<user_width$} {:<group_width$} {:>size_width$} {} {}",
            mode_string(metadata),
            metadata.nlink(),
            user_name(metadata.uid()),
            group_name(metadata.gid()),
            size_field(metadata),
            time_field(metadata),
            decorated_name(entry, flags),
        );
        if metadata.file_type().is_symlink() {
            if let Ok(target) = fs::read_link(&entry.path) {
                line.push_str(&format!(" -> {}", target.display()));
            }
        }
        println!("{line}");
    }
}

fn column_width(entries: &[Entry], field: impl Fn(&Entry) -> String) -> usize {
    entries.iter().map(|e| field(e).len()).max().unwrap_or(0)
}

/// Bonus: colorize directories, symlinks and executables on a terminal.
fn decorated_name(entry: &Entry, flags: Flags) -> String {
    let file_type = entry.metadata.file_type();
    let mode = entry.metadata.permissions().mode();
    let executable = file_type.is_file() && mode & 0o111 != 0;

    let mut name = if stdout_is_tty() {
        if file_type.is_dir() {
            format!("\x1b[1;34m{}\x1b[0m", entry.name)
        } else if file_type.is_symlink() {
            format!("\x1b[1;36m{}\x1b[0m", entry.name)
        } else if executable {
            format!("\x1b[1;32m{}\x1b[0m", entry.name)
        } else {
            entry.name.clone()
        }
    } else {
        entry.name.clone()
    };

    if flags.classify {
        if file_type.is_dir() {
            name.push('/');
        } else if file_type.is_symlink() {
            // In long format the `-> target` arrow already marks symlinks.
            if !flags.long {
                name.push('@');
            }
        } else if file_type.is_socket() {
            name.push('=');
        } else if file_type.is_fifo() {
            name.push('|');
        } else if executable {
            name.push('*');
        }
    }
    name
}

fn stdout_is_tty() -> bool {
    unsafe { libc::isatty(libc::STDOUT_FILENO) == 1 }
}

/// Permission string like `drwxr-xr-x`, including setuid/setgid/sticky.
fn mode_string(metadata: &Metadata) -> String {
    let file_type = metadata.file_type();
    let type_char = if file_type.is_dir() {
        'd'
    } else if file_type.is_symlink() {
        'l'
    } else if file_type.is_char_device() {
        'c'
    } else if file_type.is_block_device() {
        'b'
    } else if file_type.is_socket() {
        's'
    } else if file_type.is_fifo() {
        'p'
    } else {
        '-'
    };

    let mode = metadata.permissions().mode();
    let mut chars = String::with_capacity(10);
    chars.push(type_char);
    for (shift, special, special_char) in [
        (6, mode & 0o4000 != 0, 's'),
        (3, mode & 0o2000 != 0, 's'),
        (0, mode & 0o1000 != 0, 't'),
    ] {
        let bits = (mode >> shift) & 0o7;
        chars.push(if bits & 0o4 != 0 { 'r' } else { '-' });
        chars.push(if bits & 0o2 != 0 { 'w' } else { '-' });
        let execute = bits & 0o1 != 0;
        chars.push(match (execute, special) {
            (_, true) if execute => special_char,
            (_, true) => special_char.to_ascii_uppercase(),
            (true, false) => 'x',
            (false, false) => '-',
        });
    }
    chars
}

/// File size, or `major, minor` for device nodes.
fn size_field(metadata: &Metadata) -> String {
    let file_type = metadata.file_type();
    if file_type.is_char_device() || file_type.is_block_device() {
        let dev = metadata.rdev();
        format!("{}, {}", dev_major(dev), dev_minor(dev))
    } else {
        metadata.size().to_string()
    }
}

// glibc gnu_dev_major / gnu_dev_minor.
fn dev_major(dev: u64) -> u64 {
    ((dev >> 32) & 0xffff_f000) | ((dev >> 8) & 0xfff)
}

fn dev_minor(dev: u64) -> u64 {
    ((dev >> 12) & 0xffff_ff00) | (dev & 0xff)
}

/// Modification time as `Feb  5 09:21`, or `Feb  5  2019` for old files.
fn time_field(metadata: &Metadata) -> String {
    let mtime = metadata.mtime();
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        libc::localtime_r(&mtime, &mut tm);
    }

    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);

    let month = MONTHS[tm.tm_mon.clamp(0, 11) as usize];
    if mtime > now || now - mtime > SIX_MONTHS {
        format!("{month} {:>2}  {}", tm.tm_mday, 1900 + tm.tm_year)
    } else {
        format!(
            "{month} {:>2} {:02}:{:02}",
            tm.tm_mday, tm.tm_hour, tm.tm_min
        )
    }
}

fn user_name(uid: u32) -> String {
    unsafe {
        let passwd = libc::getpwuid(uid);
        if passwd.is_null() {
            return uid.to_string();
        }
        CStr::from_ptr((*passwd).pw_name)
            .to_string_lossy()
            .into_owned()
    }
}

fn group_name(gid: u32) -> String {
    unsafe {
        let group = libc::getgrgid(gid);
        if group.is_null() {
            return gid.to_string();
        }
        CStr::from_ptr((*group).gr_name)
            .to_string_lossy()
            .into_owned()
    }
}
