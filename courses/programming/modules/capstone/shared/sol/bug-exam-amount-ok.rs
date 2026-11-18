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
