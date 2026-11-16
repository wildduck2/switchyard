use std::fs;
use std::io::ErrorKind;

use crate::entry::{Category, Date, Entry};
use crate::money::{format_amount, parse_amount};

/// The entry on one line of the file, such as `2026-11-03,food,12.50,Lunch`, or what is wrong
/// with the line.
pub fn parse_line(line: &str) -> Result<Entry, String> {
    let fields: Vec<&str> = line.splitn(4, ',').collect();
    if fields.len() != 4 {
        return Err(format!(
            "a line needs 4 fields separated by commas, found {}",
            fields.len()
        ));
    }
    let date = Date::parse(fields[0])?;
    let category = Category::parse(fields[1])?;
    let amount = parse_amount(fields[2])?;
    let note = fields[3].to_string();
    Ok(Entry {
        date,
        category,
        amount,
        note,
    })
}

/// The line of the file that holds `entry`, without a line break at the end.
pub fn to_line(entry: &Entry) -> String {
    format!(
        "{},{},{},{}",
        entry.date.to_text(),
        entry.category.name(),
        format_amount(entry.amount),
        entry.note
    )
}

/// Every entry in `text`, the whole of a file, skipping blank lines; a bad line is an error that
/// starts with its line number.
pub fn parse_file(text: &str) -> Result<Vec<Entry>, String> {
    let mut entries = Vec::new();
    for (index, line) in text.lines().enumerate() {
        if line.trim().is_empty() {
            continue;
        }
        match parse_line(line) {
            Ok(entry) => entries.push(entry),
            Err(problem) => return Err(format!("line {}: {problem}", index + 1)),
        }
    }
    Ok(entries)
}

/// The text of a file that holds `entries`, one line each, each ending in a line break.
pub fn to_file(entries: &[Entry]) -> String {
    let mut text = String::new();
    for entry in entries {
        text.push_str(&to_line(entry));
        text.push('\n');
    }
    text
}

/// The entries in the file at `path`; a file that is not there yet holds none.
pub fn load(path: &str) -> Result<Vec<Entry>, String> {
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(format!("cannot read {path}: {error}")),
    };
    match parse_file(&text) {
        Ok(entries) => Ok(entries),
        Err(problem) => Err(format!("{path} {problem}")),
    }
}

/// Writes `entries` to the file at `path`, in place of what it held. The text goes to a new file
/// next to it first, which then takes the old one's place, so a save cut off halfway leaves the
/// old file whole.
pub fn save(path: &str, entries: &[Entry]) -> Result<(), String> {
    let new = format!("{path}.new");
    if let Err(error) = fs::write(&new, to_file(entries)) {
        return Err(format!("cannot write {new}: {error}"));
    }
    match fs::rename(&new, path) {
        Ok(()) => Ok(()),
        Err(error) => Err(format!("cannot write {path}: {error}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_and_back() {
        let line = "2026-11-03,food,12.50,Lunch, with Sam";
        let entry = parse_line(line).unwrap();
        assert_eq!(entry.amount, 1250);
        assert_eq!(entry.note, "Lunch, with Sam");
        assert_eq!(to_line(&entry), line);
        assert!(parse_line("2026-11-03,food").is_err());
    }

    #[test]
    fn a_bad_line_names_its_number() {
        let text = "2026-11-01,rent,650.00,November rent\n\n2026-11-03,food,12;50,Lunch\n";
        assert_eq!(
            parse_file(text),
            Err("line 3: amount `12;50` should look like 12.50".to_string())
        );
    }

    #[test]
    fn a_file_and_back() {
        let text = "2026-11-01,rent,650.00,November rent\n2026-11-03,food,12.50,\n";
        let entries = parse_file(text).unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(to_file(&entries), text);
    }

    #[test]
    fn save_then_load() {
        let file = std::env::temp_dir().join("budget-save-then-load.txt");
        let path = file.to_str().unwrap();
        let entries = parse_file("2026-11-03,food,12.50,Lunch\n").unwrap();
        save(path, &entries).unwrap();
        assert_eq!(load(path), Ok(entries));
        fs::remove_file(path).unwrap();
        assert_eq!(load(path), Ok(Vec::new()));
    }
}
