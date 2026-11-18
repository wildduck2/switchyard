/// Cents written as money, with two decimal places: 1250 is `12.50`.
pub fn format_amount(cents: u64) -> String {
    format!("{}.{:02}", cents / 100, cents % 100)
}

/// Whether `text` is one or more of the digits 0 to 9, and nothing else.
pub fn all_digits(text: &str) -> bool {
    !text.is_empty() && text.chars().all(|c| c.is_ascii_digit())
}

/// The amount of money written in `text`, such as `12.50`, in cents, or what is wrong with it.
pub fn parse_amount(text: &str) -> Result<u64, String> {
    let parts: Vec<&str> = text.split('.').collect();
    if parts.len() > 2 || !all_digits(parts[0]) || (parts.len() == 2 && !all_digits(parts[1])) {
        return Err(format!("amount `{text}` should look like 12.50"));
    }
    let whole = parts[0];
    let fraction = if parts.len() == 2 { parts[1] } else { "" };
    if fraction.len() > 2 {
        return Err(format!("amount `{text}` has more than two decimal places"));
    }
    if whole.len() > 6 {
        return Err(format!("amount `{text}` is over the largest, 999999.99"));
    }
    let mut cents: u64 = whole.parse::<u64>().unwrap() * 100;
    if fraction.len() == 1 {
        cents += fraction.parse::<u64>().unwrap() * 10;
    } else if fraction.len() == 2 {
        cents += fraction.parse::<u64>().unwrap();
    }
    if cents == 0 {
        return Err(format!("amount `{text}` must be more than 0.00"));
    }
    Ok(cents)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_amount_writes_two_decimal_places() {
        assert_eq!(format_amount(1250), "12.50");
        assert_eq!(format_amount(1205), "12.05");
        assert_eq!(format_amount(5), "0.05");
        assert_eq!(format_amount(65000), "650.00");
    }

    #[test]
    fn parse_amount_reads_money() {
        assert_eq!(parse_amount("12.50"), Ok(1250));
        assert_eq!(parse_amount("12"), Ok(1200));
        assert_eq!(parse_amount("12.5"), Ok(1250));
        assert_eq!(parse_amount("0.99"), Ok(99));
        assert_eq!(parse_amount("999999.99"), Ok(99999999));
    }

    #[test]
    fn parse_amount_refuses_what_is_not_money() {
        assert!(parse_amount("12,50").is_err());
        assert!(parse_amount("12.345").is_err());
        assert!(parse_amount("-3").is_err());
        assert!(parse_amount("").is_err());
        assert!(parse_amount("0").is_err());
        assert!(parse_amount("1000000").is_err());
    }
}
