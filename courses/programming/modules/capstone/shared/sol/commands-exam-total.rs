use crate::entry::{Category, Date, Entry};
use crate::money::{format_amount, parse_amount};
use crate::report::report;
use crate::store::{load, save};

/// What the person asked the tracker to do.
#[derive(Debug, PartialEq)]
pub enum Command {
    /// Add this entry.
    Add(Entry),
    /// Show every entry, numbered from 1.
    List,
    /// Remove the entry with this number, counting from 1 as `list` does.
    Remove(usize),
    /// Show the totals by month and by category.
    Report,
    /// Show the total spent in this category.
    Total(Category),
}

/// The command that `args`, the words typed after the program's name, ask for, or what is wrong
/// with them.
pub fn parse_args(args: &[String]) -> Result<Command, String> {
    if args.is_empty() {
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
            if note.contains('\n') || note.contains('\r') {
                return Err("a note cannot hold a line break".to_string());
            }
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
        "report" => {
            if args.len() > 1 {
                return Err("report takes nothing after it".to_string());
            }
            Ok(Command::Report)
        }
        "total" => {
            if args.len() != 2 {
                return Err("total needs one category".to_string());
            }
            Ok(Command::Total(Category::parse(&args[1])?))
        }
        other => Err(format!("unknown command `{other}`")),
    }
}

/// The numbered table of `entries` that `list` prints, or a note that there are none.
pub fn list(entries: &[Entry]) -> String {
    if entries.is_empty() {
        return "no entries yet\n".to_string();
    }
    let mut text = String::new();
    for (index, entry) in entries.iter().enumerate() {
        let line = format!(
            "{:>3}  {}  {:<9}  {:>9}  {}",
            index + 1,
            entry.date.to_text(),
            entry.category.name(),
            format_amount(entry.amount),
            entry.note
        );
        text.push_str(line.trim_end());
        text.push('\n');
    }
    text
}

/// Takes entry `number`, counting from 1 as `list` does, out of `entries`, and returns it.
pub fn remove(entries: &mut Vec<Entry>, number: usize) -> Result<Entry, String> {
    if number < 1 || number > entries.len() {
        return Err(format!(
            "there is no entry {number}; the list has {}",
            entries.len()
        ));
    }
    Ok(entries.remove(number - 1))
}

/// Carries out what `args` ask for on the entries in the file at `path`, and returns the text to
/// print.
pub fn run(args: &[String], path: &str) -> Result<String, String> {
    let command = parse_args(args)?;
    let mut entries = load(path)?;
    match command {
        Command::Add(entry) => {
            let text = format!("added: {}\n", entry.describe());
            entries.push(entry);
            save(path, &entries)?;
            Ok(text)
        }
        Command::List => Ok(list(&entries)),
        Command::Remove(number) => {
            let entry = remove(&mut entries, number)?;
            save(path, &entries)?;
            Ok(format!("removed: {}\n", entry.describe()))
        }
        Command::Report => Ok(report(&entries)),
        Command::Total(category) => {
            let mut cents = 0;
            for entry in &entries {
                if entry.category == category {
                    cents += entry.amount;
                }
            }
            Ok(format!("{}: {}\n", category.name(), format_amount(cents)))
        }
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

    #[test]
    fn remove_counts_from_one() {
        let text = "2026-11-01,rent,650.00,\n2026-11-03,food,12.50,Lunch\n";
        let mut entries = crate::store::parse_file(text).unwrap();
        let removed = remove(&mut entries, 1).unwrap();
        assert_eq!(removed.category, Category::Rent);
        assert_eq!(entries.len(), 1);
        assert!(remove(&mut entries, 2).is_err());
    }

    #[test]
    fn total_adds_up_one_category() {
        let file = std::env::temp_dir().join("budget-total.txt");
        let path = file.to_str().unwrap();
        std::fs::write(
            path,
            "2026-11-01,rent,650.00,\n2026-11-03,food,12.50,\n2026-10-28,food,20.00,\n",
        )
        .unwrap();
        assert_eq!(
            run(&words("total food"), path),
            Ok("food: 32.50\n".to_string())
        );
        assert_eq!(
            run(&words("total fun"), path),
            Ok("fun: 0.00\n".to_string())
        );
        assert!(run(&words("total"), path).is_err());
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn a_note_cannot_hold_a_line_break() {
        assert_eq!(
            parse_args(&words("add 2026-11-03 food 1.00 two\nlines")),
            Err("a note cannot hold a line break".to_string())
        );
    }

    #[test]
    fn the_tracker_end_to_end() {
        let file = std::env::temp_dir().join("budget-end-to-end.txt");
        let path = file.to_str().unwrap();
        let _ = std::fs::remove_file(path);
        assert_eq!(
            run(&words("list"), path),
            Ok("no entries yet\n".to_string())
        );
        assert_eq!(
            run(&words("add 2026-11-01 rent 650 November rent"), path),
            Ok("added: 2026-11-01 rent 650.00 November rent\n".to_string())
        );
        run(&words("add 2026-11-03 food 12.50 Lunch"), path).unwrap();
        assert_eq!(
            run(&words("remove 1"), path),
            Ok("removed: 2026-11-01 rent 650.00 November rent\n".to_string())
        );
        assert_eq!(
            run(&words("list"), path),
            Ok("  1  2026-11-03  food           12.50  Lunch\n".to_string())
        );
        std::fs::remove_file(path).unwrap();
    }
}
