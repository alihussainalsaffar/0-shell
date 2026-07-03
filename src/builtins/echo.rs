/// `echo [-n] [args...]` — print the arguments separated by spaces.
pub fn run(args: &[String]) {
    let mut args = args;
    let mut newline = true;
    if args.first().map(String::as_str) == Some("-n") {
        newline = false;
        args = &args[1..];
    }

    print!("{}", args.join(" "));
    if newline {
        println!();
    }
}
