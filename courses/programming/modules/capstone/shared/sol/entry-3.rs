/// What an entry was spent on.
#[derive(Debug, Clone, Copy, PartialEq)]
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
}
