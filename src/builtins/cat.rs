use std::fs::File;
use std::io::{self, Read, Write};

use super::error_message;
use crate::input::{self, Chunk};

/// `cat [files...]` — concatenate files (or stdin) to standard output.
pub fn run(args: &[String]) {
    if args.is_empty() {
        // No file: echo stdin until EOF (Ctrl+D) or Ctrl+C, like the real cat.
        copy_stdin();
        return;
    }

    for path in args {
        match File::open(path) {
            Ok(mut file) => copy_stream(&mut file),
            Err(error) => eprintln!("cat: {path}: {}", error_message(&error)),
        }
    }
}

fn copy_stdin() {
    let stdout = io::stdout();
    let mut out = stdout.lock();
    let mut buffer = [0u8; 32 * 1024];
    loop {
        match input::read(&mut buffer) {
            Ok(Chunk::Data(n)) => {
                if out
                    .write_all(&buffer[..n])
                    .and_then(|_| out.flush())
                    .is_err()
                {
                    break;
                }
            }
            Ok(Chunk::Eof) => break,
            Ok(Chunk::Interrupted) => {
                // Ctrl+C ends cat; the next prompt starts on a new line.
                out.write_all(b"\n").ok();
                break;
            }
            Err(error) => {
                eprintln!("cat: -: {}", error_message(&error));
                break;
            }
        }
    }
    out.flush().ok();
}

fn copy_stream(reader: &mut dyn Read) {
    let stdout = io::stdout();
    let mut out = stdout.lock();
    let mut buffer = [0u8; 32 * 1024];
    loop {
        match reader.read(&mut buffer) {
            Ok(0) => break,
            Ok(n) => {
                if out.write_all(&buffer[..n]).is_err() {
                    break;
                }
            }
            Err(error) => {
                eprintln!("cat: {}", error_message(&error));
                break;
            }
        }
    }
    out.flush().ok();
}
