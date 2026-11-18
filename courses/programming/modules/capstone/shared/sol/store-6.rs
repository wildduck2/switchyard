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
}
