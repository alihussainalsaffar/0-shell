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

    // Like ls: errors first, then every file argument in one listing,
    // then each directory under its own header.
    let show_headers = paths.len() > 1;
    let mut files = Vec::new();
    let mut dirs = Vec::new();
    for path in paths {
        let path = Path::new(path);
        match argument_metadata(path, flags) {
            Ok(metadata) => {
                let entry = Entry {
                    name: path.display().to_string(),
                    path: path.to_path_buf(),
                    metadata,
                };
                if entry.metadata.is_dir() {
                    dirs.push(entry);
                } else {
                    files.push(entry);
                }
            }
            Err(error) => eprintln!(
                "ls: cannot access '{}': {}",
                path.display(),
                error_message(&error)
            ),
        }
    }
    files.sort_by_key(|entry| sort_key(&entry.name));
    dirs.sort_by_key(|entry| sort_key(&entry.name));

    let mut first = files.is_empty();
    if !files.is_empty() {
        if flags.long {
            // GNU sizes the columns over every argument, directories included.
            print_long(&files, &dirs, flags);
        } else {
            print_entries(files, flags, false);
        }
    }
    for dir in dirs {
        if !first {
            println!();
        }
        first = false;
        list_dir(&dir.path, flags, show_headers);
    }
}

/// A symlink to a directory given as an argument is followed, unless -l or
/// -F ask about the link itself (same rule as GNU ls).
fn argument_metadata(path: &Path, flags: Flags) -> std::io::Result<Metadata> {
    let metadata = path.symlink_metadata()?;
    if metadata.file_type().is_symlink() && !flags.long && !flags.classify {
        if let Ok(target) = path.metadata() {
            if target.is_dir() {
                return Ok(target);
            }
        }
    }
    Ok(metadata)
}

fn list_dir(path: &Path, flags: Flags, show_header: bool) {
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

/// Same order as ls in an en_US locale: letters and digits first, ignoring
/// case and punctuation (`.hidden` sorts as `hidden`, `a_b` near `ab`).
fn sort_key(name: &str) -> (String, String, String) {
    let letters: String = name
        .chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect();
    (letters, name.to_lowercase(), name.to_string())
}

fn print_entries(entries: Vec<Entry>, flags: Flags, is_directory: bool) {
    if flags.long {
        if is_directory {
            let blocks: u64 = entries.iter().map(|e| e.metadata.blocks()).sum();
            println!("total {}", blocks / 2); // 512B blocks -> 1K blocks
        }
        print_long(&entries, &[], flags);
    } else {
        let names: Vec<String> = entries
            .iter()
            .map(|entry| decorated_name(entry, flags))
            .collect();
        print_names(&names);
    }
}

/// Like ls: columns on a terminal, one name per line when piped.
fn print_names(names: &[String]) {
    if !stdout_is_tty() {
        for name in names {
            println!("{name}");
        }
        return;
    }

    let widths: Vec<usize> = names.iter().map(|name| visible_width(name)).collect();
    let (rows, column_widths) = column_layout(&widths, terminal_width());
    for row in 0..rows {
        let mut line = String::new();
        for (column, width) in column_widths.iter().enumerate() {
            let index = column * rows + row;
            let Some(name) = names.get(index) else {
                break;
            };
            line.push_str(name);
            if index + rows < names.len() {
                line.push_str(&" ".repeat(width - widths[index]));
            }
        }
        println!("{line}");
    }
}

/// The most columns that fit in `line_width`, filled top to bottom.
/// Returns the row count and each column's width (separator included).
fn column_layout(widths: &[usize], line_width: usize) -> (usize, Vec<usize>) {
    const GAP: usize = 2;
    let count = widths.len();
    for columns in (1..=count).rev() {
        let rows = count.div_ceil(columns);
        let column_widths: Vec<usize> = widths
            .chunks(rows)
            .map(|column| column.iter().max().unwrap_or(&0) + GAP)
            .collect();
        let total = column_widths.iter().sum::<usize>() - GAP;
        // Strictly narrower, as GNU ls keeps the last terminal column free.
        if total < line_width || columns == 1 {
            return (rows, column_widths);
        }
    }
    (0, Vec::new())
}

fn terminal_width() -> usize {
    let mut size: libc::winsize = unsafe { std::mem::zeroed() };
    let ok = unsafe { libc::ioctl(libc::STDOUT_FILENO, libc::TIOCGWINSZ, &mut size) } == 0;
    if ok && size.ws_col > 0 {
        return size.ws_col as usize;
    }
    std::env::var("COLUMNS")
        .ok()
        .and_then(|columns| columns.parse().ok())
        .unwrap_or(80)
}

/// Printed width of a name, skipping the color escape sequences.
fn visible_width(text: &str) -> usize {
    let mut width = 0;
    let mut in_escape = false;
    for c in text.chars() {
        match c {
            '\x1b' => in_escape = true,
            'm' if in_escape => in_escape = false,
            _ if in_escape => {}
            _ => width += 1,
        }
    }
    width
}

/// Long listing of `entries`; the columns are sized over `entries` and
/// `also_sized` together.
fn print_long(entries: &[Entry], also_sized: &[Entry], flags: Flags) {
    // Right-align the numeric columns like the real ls does. Device nodes
    // align their major and minor numbers separately: "10,  58".
    let sized: Vec<&Entry> = entries.iter().chain(also_sized).collect();
    let links_width = column_width(&sized, |e| e.metadata.nlink().to_string());
    let user_width = column_width(&sized, |e| user_name(e.metadata.uid()));
    let group_width = column_width(&sized, |e| group_name(e.metadata.gid()));
    let major_width = column_width(&sized, |e| {
        device(&e.metadata).map_or(String::new(), |(major, _)| major.to_string())
    });
    let minor_width = column_width(&sized, |e| {
        device(&e.metadata).map_or(String::new(), |(_, minor)| minor.to_string())
    });
    let size = |metadata: &Metadata| match device(metadata) {
        Some((major, minor)) => format!("{major:>major_width$}, {minor:>minor_width$}"),
        None => metadata.size().to_string(),
    };
    let size_width = column_width(&sized, |e| size(&e.metadata));

    for entry in entries {
        let metadata = &entry.metadata;
        let mut line = format!(
            "{} {:>links_width$} {:<user_width$} {:<group_width$} {:>size_width$} {} {}",
            mode_string(metadata),
            metadata.nlink(),
            user_name(metadata.uid()),
            group_name(metadata.gid()),
            size(metadata),
            time_field(metadata),
            decorated_name(entry, flags),
        );
        if metadata.file_type().is_symlink() {
            if let Ok(target) = fs::read_link(&entry.path) {
                line.push_str(&format!(" -> {}", target.display()));
                // With -F the arrow's target gets its own indicator: `-> docs/`.
                if flags.classify {
                    if let Ok(target_metadata) = entry.path.metadata() {
                        line.push_str(indicator(&target_metadata));
                    }
                }
            }
        }
        println!("{line}");
    }
}

fn column_width(entries: &[&Entry], field: impl Fn(&Entry) -> String) -> usize {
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
        if file_type.is_symlink() {
            // In long format the `-> target` arrow already marks symlinks.
            if !flags.long {
                name.push('@');
            }
        } else {
            name.push_str(indicator(&entry.metadata));
        }
    }
    name
}

/// The -F suffix for a file type: `/` dir, `*` executable, `|` fifo, `=` socket.
fn indicator(metadata: &Metadata) -> &'static str {
    let file_type = metadata.file_type();
    if file_type.is_dir() {
        "/"
    } else if file_type.is_symlink() {
        "@"
    } else if file_type.is_socket() {
        "="
    } else if file_type.is_fifo() {
        "|"
    } else if file_type.is_file() && metadata.permissions().mode() & 0o111 != 0 {
        "*"
    } else {
        ""
    }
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

/// `(major, minor)` numbers for device nodes, `None` for other files.
fn device(metadata: &Metadata) -> Option<(u64, u64)> {
    let file_type = metadata.file_type();
    if file_type.is_char_device() || file_type.is_block_device() {
        let dev = metadata.rdev();
        Some((dev_major(dev), dev_minor(dev)))
    } else {
        None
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

#[cfg(test)]
mod tests {
    use super::{column_layout, sort_key, visible_width};

    #[test]
    fn sorts_like_ls_ignoring_case_dots_and_punctuation() {
        let mut names = vec![
            "Zeta",
            "README.md",
            ".hidden",
            "readme_link",
            "alpha",
            "docs",
        ];
        names.sort_by_key(|name| sort_key(name));
        assert_eq!(
            names,
            [
                "alpha",
                "docs",
                ".hidden",
                "readme_link",
                "README.md",
                "Zeta"
            ]
        );
    }

    #[test]
    fn everything_on_one_line_when_it_fits() {
        // "a  bb  ccc" is 10 characters wide.
        assert_eq!(column_layout(&[1, 2, 3], 11), (1, vec![3, 4, 5]));
    }

    #[test]
    fn wraps_into_columns_filled_top_to_bottom() {
        // Too wide for one line: two rows, columns sized by their widest name.
        let (rows, widths) = column_layout(&[1, 2, 3], 10);
        assert_eq!(rows, 2);
        assert_eq!(widths, [4, 5]);
    }

    #[test]
    fn color_codes_have_no_width() {
        assert_eq!(visible_width("\x1b[1;34mdocs\x1b[0m/"), 5);
    }
}
