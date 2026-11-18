pub fn parse_args(args: &[String]) -> Result<Command, String> {
    if args.len() == 0 {
        return Err("no command given".to_string());
    }
    match args[0].as_str() {
        "add" => {
            if args.len() < 4 {
                return Err("add needs a date, a category and an amount".to_string());
            }
            let date = Date::parse(&args[1])?;
            let category = Category::parse(&args[2])?;
            let amount = parse_amount(&args[3])?;
            let note = args[4..].join(" ");
            if note.contains('\n') || note.contains('\r') {
                return Err("a note cannot hold a line break".to_string());
            }
            Ok(Command::Add(Entry {
                date,
                category,
                amount,
                note,
            }))
        }
        "list" => {
            if args.len() > 1 {
                return Err("list takes nothing after it".to_string());
            }
            Ok(Command::List)
        }
        "remove" => {
            if args.len() != 2 {
                return Err("remove needs one entry number".to_string());
            }
            match args[1].parse::<usize>() {
                Ok(number) if number >= 1 => Ok(Command::Remove(number)),
                _ => Err(format!(
                    "entry number `{}` should be a whole number from 1",
                    args[1]
                )),
            }
        }
        "report" => {
            if args.len() > 1 {
                return Err("report takes nothing after it".to_string());
            }
            Ok(Command::Report)
        }
        other => Err(format!("unknown command `{other}`")),
    }
}
