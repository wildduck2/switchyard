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
