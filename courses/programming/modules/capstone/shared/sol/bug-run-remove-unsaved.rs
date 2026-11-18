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
            Ok(format!("removed: {}\n", entry.describe()))
        }
        Command::Report => Ok(report(&entries)),
    }
}
