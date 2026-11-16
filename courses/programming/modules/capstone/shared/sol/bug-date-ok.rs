    pub fn parse(text: &str) -> Result<Date, String> {
        let digits = |part: &str, count: usize| part.len() == count && part.chars().all(|c| c.is_ascii_digit());
        let parts: Vec<&str> = text.split('-').collect();
        if parts.len() != 3 || !digits(parts[0], 4) || !digits(parts[1], 2) || !digits(parts[2], 2) {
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
