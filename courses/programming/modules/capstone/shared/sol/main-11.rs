use std::env;
use std::process;

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match budget::commands::run(&args, "budget.txt") {
        Ok(text) => print!("{text}"),
        Err(message) => {
            eprintln!("budget: {message}");
            process::exit(1);
        }
    }
}
