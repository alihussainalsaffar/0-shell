//! Reading stdin with plain read(2), so that Ctrl+C can interrupt a read.
//!
//! `std::io::Stdin` retries on EINTR, which would leave a blocked prompt (or
//! a `cat` waiting for input) stuck after Ctrl+C. Reading the file descriptor
//! directly lets us notice the signal and give control back to the shell.

use std::io;
use std::sync::atomic::{AtomicBool, Ordering};

static INTERRUPTED: AtomicBool = AtomicBool::new(false);

extern "C" fn on_sigint(_signal: libc::c_int) {
    // Only async-signal-safe work here: just remember it happened.
    INTERRUPTED.store(true, Ordering::SeqCst);
}

/// Bonus: Ctrl+C must not kill the shell. The handler is installed without
/// SA_RESTART so a blocking read(2) returns EINTR instead of being resumed.
pub fn handle_sigint() {
    unsafe {
        let mut action: libc::sigaction = std::mem::zeroed();
        action.sa_sigaction = on_sigint as *const () as usize;
        libc::sigemptyset(&mut action.sa_mask);
        action.sa_flags = 0;
        libc::sigaction(libc::SIGINT, &action, std::ptr::null_mut());
    }
}

pub enum Chunk {
    Data(usize),
    Eof,
    Interrupted,
}

/// One read(2) from stdin into `buffer`.
pub fn read(buffer: &mut [u8]) -> io::Result<Chunk> {
    loop {
        let n = unsafe { libc::read(libc::STDIN_FILENO, buffer.as_mut_ptr().cast(), buffer.len()) };
        if n > 0 {
            return Ok(Chunk::Data(n as usize));
        }
        if n == 0 {
            return Ok(Chunk::Eof);
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::Interrupted {
            return Err(error);
        }
        if INTERRUPTED.swap(false, Ordering::SeqCst) {
            return Ok(Chunk::Interrupted);
        }
        // Another signal interrupted the read: just try again.
    }
}

pub enum Line {
    Text(String),
    Eof,
    Interrupted,
}

/// Read one line from stdin (the trailing newline is kept).
pub fn read_line() -> io::Result<Line> {
    // A Ctrl+C pressed while a command was running is not for this prompt.
    INTERRUPTED.store(false, Ordering::SeqCst);

    let mut bytes = Vec::new();
    let mut byte = [0u8; 1];
    loop {
        match read(&mut byte)? {
            Chunk::Data(_) => {
                bytes.push(byte[0]);
                if byte[0] == b'\n' {
                    break;
                }
            }
            Chunk::Eof if bytes.is_empty() => return Ok(Line::Eof),
            Chunk::Eof => break,
            Chunk::Interrupted => return Ok(Line::Interrupted),
        }
    }
    Ok(Line::Text(String::from_utf8_lossy(&bytes).into_owned()))
}
