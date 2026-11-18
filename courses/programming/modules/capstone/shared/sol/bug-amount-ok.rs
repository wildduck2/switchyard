pub fn parse_amount(text: &str) -> Result<u64, String> {
    let digits = |part: &str| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit());
    let parts: Vec<&str> = text.split('.').collect();
    if parts.len() > 2 || !digits(parts[0]) || (parts.len() == 2 && !digits(parts[1])) {
        return Err(format!("amount `{text}` should look like 12.50"));
    }
    let fraction = if parts.len() == 2 { parts[1] } else { "" };
    if fraction.len() > 2 {
        return Err(format!("amount `{text}` has more than two decimal places"));
    }
    if parts[0].len() > 6 {
        return Err(format!("amount `{text}` is over the largest, 999999.99"));
    }
    let cents = parts[0].parse::<u64>().unwrap() * 100 + format!("{fraction:0<2}").parse::<u64>().unwrap();
    if cents == 0 {
        return Err(format!("amount `{text}` must be more than 0.00"));
    }
    Ok(cents)
}
