/// Split a line into `;`-separated commands, without breaking quotes.
pub fn split_commands(line: &str) -> Vec<String> {
    let mut commands = Vec::new();
    let mut current = String::new();
    let mut quote: Option<char> = None;
    let mut escaped = false;

    for c in line.chars() {
        if escaped {
            current.push(c);
            escaped = false;
            continue;
        }
        match c {
            '\\' if quote != Some('\'') => {
                current.push(c);
                escaped = true;
            }
            '\'' | '"' => {
                current.push(c);
                quote = match quote {
                    Some(open) if open == c => None,
                    Some(open) => Some(open),
                    None => Some(c),
                };
            }
            ';' if quote.is_none() => commands.push(std::mem::take(&mut current)),
            _ => current.push(c),
        }
    }
    commands.push(current);
    commands
}

/// Split a command line into words, honouring single quotes, double quotes
/// and backslash escapes — no globbing, no expansion, just words.
pub fn tokenize(input: &str) -> Result<Vec<String>, String> {
    let mut words = Vec::new();
    let mut current = String::new();
    let mut has_word = false; // distinguishes `""` (empty word) from nothing
    let mut chars = input.chars().peekable();

    while let Some(c) = chars.next() {
        match c {
            ' ' | '\t' | '\n' | '\r' => {
                if has_word {
                    words.push(std::mem::take(&mut current));
                    has_word = false;
                }
            }
            '\'' => {
                has_word = true;
                loop {
                    match chars.next() {
                        Some('\'') => break,
                        Some(inner) => current.push(inner),
                        None => return Err("unclosed single quote".into()),
                    }
                }
            }
            '"' => {
                has_word = true;
                loop {
                    match chars.next() {
                        Some('"') => break,
                        Some('\\') => match chars.next() {
                            // Inside double quotes only these are special.
                            Some(esc @ ('"' | '\\' | '$' | '`')) => current.push(esc),
                            Some(other) => {
                                current.push('\\');
                                current.push(other);
                            }
                            None => return Err("unclosed double quote".into()),
                        },
                        Some(inner) => current.push(inner),
                        None => return Err("unclosed double quote".into()),
                    }
                }
            }
            '\\' => match chars.next() {
                Some('\n') => {} // line continuation
                Some(esc) => {
                    has_word = true;
                    current.push(esc);
                }
                None => return Err("trailing backslash".into()),
            },
            other => {
                has_word = true;
                current.push(other);
            }
        }
    }

    if has_word {
        words.push(current);
    }
    Ok(words)
}

#[cfg(test)]
mod tests {
    use super::tokenize;

    fn words(input: &str) -> Vec<String> {
        tokenize(input).unwrap()
    }

    #[test]
    fn splits_on_whitespace() {
        assert_eq!(words("echo hello  world"), ["echo", "hello", "world"]);
    }

    #[test]
    fn double_quotes_keep_spaces() {
        assert_eq!(words("echo \"Hello There\""), ["echo", "Hello There"]);
    }

    #[test]
    fn single_quotes_are_literal() {
        assert_eq!(words("echo 'a \"b\" c'"), ["echo", "a \"b\" c"]);
    }

    #[test]
    fn escaped_space_joins_words() {
        assert_eq!(words("cat my\\ file"), ["cat", "my file"]);
    }

    #[test]
    fn empty_quotes_make_empty_word() {
        assert_eq!(words("echo \"\""), ["echo", ""]);
    }

    #[test]
    fn unclosed_quote_is_an_error() {
        assert!(tokenize("echo \"oops").is_err());
    }

    #[test]
    fn semicolon_splits_commands() {
        assert_eq!(
            super::split_commands("mkdir a; cd a ;pwd"),
            ["mkdir a", " cd a ", "pwd"]
        );
    }

    #[test]
    fn semicolon_inside_quotes_is_kept() {
        assert_eq!(super::split_commands("echo \"a;b\""), ["echo \"a;b\""]);
    }
}
