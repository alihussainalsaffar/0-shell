use super::error_message;

/// `pwd` — print the current working directory.
pub fn run(_args: &[String]) {
    match std::env::current_dir() {
        Ok(path) => println!("{}", path.display()),
        Err(error) => eprintln!("pwd: {}", error_message(&error)),
    }
}
