use crate::money::{all_digits, format_amount};

/// What an entry was spent on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Category {
    Food,
    Rent,
    Transport,
    Bills,
    Fun,
    Other,
}

impl Category {
    /// The category called `text`, such as `food`, or an error naming the text.
    pub fn parse(text: &str) -> Result<Category, String> {
        match text {
            "food" => Ok(Category::Food),
            "rent" => Ok(Category::Rent),
            "transport" => Ok(Category::Transport),
            "bills" => Ok(Category::Bills),
            "fun" => Ok(Category::Fun),
            "other" => Ok(Category::Other),
            _ => Err(format!(
                "unknown category `{text}` (use food, rent, transport, bills, fun or other)"
            )),
        }
    }

    /// The category's name, the way the file and the commands write it.
    pub fn name(&self) -> &str {
        match self {
            Category::Food => "food",
            Category::Rent => "rent",
            Category::Transport => "transport",
            Category::Bills => "bills",
            Category::Fun => "fun",
            Category::Other => "other",
        }
    }
}

/// A day, such as 2026-11-03.
#[derive(Debug, PartialEq)]
pub struct Date {
    pub year: u32,
    pub month: u32,
    pub day: u32,
}

impl Date {
    /// The date written as `YYYY-MM-DD` in `text`, or what is wrong with it.
    pub fn parse(text: &str) -> Result<Date, String> {
        let parts: Vec<&str> = text.split('-').collect();
        if parts.len() != 3
            || parts[0].len() != 4
            || parts[1].len() != 2
            || parts[2].len() != 2
            || !all_digits(parts[0])
            || !all_digits(parts[1])
            || !all_digits(parts[2])
        {
            return Err(format!("date `{text}` should look like 2026-11-03"));
        }
        let year: u32 = parts[0].parse().unwrap();
        let month: u32 = parts[1].parse().unwrap();
        let day: u32 = parts[2].parse().unwrap();
        if month < 1 || month > 12 {
            return Err(format!("date `{text}` has no month {month}"));
        }
        if day < 1 || day > 31 {
            return Err(format!("date `{text}` has no day {day}"));
        }
        Ok(Date { year, month, day })
    }

    /// The date as `YYYY-MM-DD`, such as `2026-11-03`.
    pub fn to_text(&self) -> String {
        format!("{:04}-{:02}-{:02}", self.year, self.month, self.day)
    }

    /// The month the date is in, as `YYYY-MM`, such as `2026-11`.
    pub fn year_month(&self) -> String {
        format!("{:04}-{:02}", self.year, self.month)
    }
}

/// One thing money was spent on.
#[derive(Debug, PartialEq)]
pub struct Entry {
    pub date: Date,
    pub category: Category,
    pub amount: u64,
    pub note: String,
}

impl Entry {
    /// The entry on one line for people, such as `2026-11-03 food 12.50 Lunch with Sam`.
    pub fn describe(&self) -> String {
        let text = format!(
            "{} {} {}",
            self.date.to_text(),
            self.category.name(),
            format_amount(self.amount)
        );
        if self.note.is_empty() {
            text
        } else {
            format!("{text} {}", self.note)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn category_names_go_both_ways() {
        assert_eq!(Category::parse("food"), Ok(Category::Food));
        assert_eq!(Category::parse("other"), Ok(Category::Other));
        assert_eq!(Category::Transport.name(), "transport");
        assert!(Category::parse("Food").is_err());
        assert!(Category::parse("toys").is_err());
    }

    #[test]
    fn date_parses_and_writes_back() {
        let date = Date::parse("2026-11-03").unwrap();
        assert_eq!(date, Date { year: 2026, month: 11, day: 3 });
        assert_eq!(date.to_text(), "2026-11-03");
        assert_eq!(date.year_month(), "2026-11");
    }

    #[test]
    fn date_refuses_what_is_not_a_date() {
        assert!(Date::parse("2026-13-01").is_err());
        assert!(Date::parse("2026-00-01").is_err());
        assert!(Date::parse("2026-11-32").is_err());
        assert!(Date::parse("2026-11-00").is_err());
        assert!(Date::parse("2026/11/03").is_err());
        assert!(Date::parse("2026-11-3").is_err());
    }

    #[test]
    fn describe_leaves_out_an_empty_note() {
        let mut entry = Entry {
            date: Date::parse("2026-11-03").unwrap(),
            category: Category::Food,
            amount: 1250,
            note: "Lunch with Sam".to_string(),
        };
        assert_eq!(entry.describe(), "2026-11-03 food 12.50 Lunch with Sam");
        entry.note = String::new();
        assert_eq!(entry.describe(), "2026-11-03 food 12.50");
    }
}
