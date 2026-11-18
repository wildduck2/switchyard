use crate::entry::{Category, Date, Entry};
use crate::money::parse_amount;

/// What the person asked the tracker to do.
#[derive(Debug, PartialEq)]
pub enum Command {
    Add(Entry),
    List,
    Remove(usize),
}

/// The command that `args`, the words typed after the program's name, ask for, or what is wrong
/// with them.
pub fn parse_args(args: &[String]) -> Result<Command, String> {
    if args.len() == 0 {
        return Err("no command given".to_string());
    }
    match args[0].as_str() {
        "add" => {
            if args.len() < 4 {
                return Err("add needs a date, a category and an amount".to_string());
            }
            let date = Date::parse(&args[1])?;
            let category = Category::parse(&args[2])?;
            let amount = parse_amount(&args[3])?;
            let note = args[4..].join(" ");
            Ok(Command::Add(Entry {
                date,
                category,
                amount,
                note,
            }))
        }
        "list" => {
            if args.len() > 1 {
                return Err("list takes nothing after it".to_string());
            }
            Ok(Command::List)
        }
        "remove" => {
            if args.len() != 2 {
                return Err("remove needs one entry number".to_string());
            }
            match args[1].parse::<usize>() {
                Ok(number) if number >= 1 => Ok(Command::Remove(number)),
                _ => Err(format!(
                    "entry number `{}` should be a whole number from 1",
                    args[1]
                )),
            }
        }
        other => Err(format!("unknown command `{other}`")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The words of `text`, split at each space, the way the shell hands them to the program.
    fn words(text: &str) -> Vec<String> {
        text.split(' ').map(|word| word.to_string()).collect()
    }

    #[test]
    fn add_joins_the_note() {
        let command = parse_args(&words("add 2026-11-03 food 12.50 Lunch with Sam")).unwrap();
        let Command::Add(entry) = command else {
            panic!("not an add: {command:?}");
        };
        assert_eq!(entry.amount, 1250);
        assert_eq!(entry.note, "Lunch with Sam");
    }

    #[test]
    fn bad_commands_say_why() {
        assert_eq!(parse_args(&[]), Err("no command given".to_string()));
        assert_eq!(
            parse_args(&words("remove two")),
            Err("entry number `two` should be a whole number from 1".to_string())
        );
        assert!(parse_args(&words("add 2026-11-03 food")).is_err());
        assert!(parse_args(&words("lst")).is_err());
    }
}
