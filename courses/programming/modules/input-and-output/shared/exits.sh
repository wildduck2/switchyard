# the exit-codes lesson's programs, one package each in /home/learner/lab/input-and-output
@include mk.sh
mk /home/learner/lab/input-and-output/count_lines <<'RS'
use std::env;
use std::fs;

// prints how many lines the file in the first argument has: `count_lines notes.txt`
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: count_lines FILE");
        return;
    }
    let name = &args[1];
    match fs::read_to_string(name) {
        Ok(text) => println!("{}", text.lines().count()),
        Err(error) => println!("count_lines: cannot read {name}: {error}"),
    }
}
RS
mk /home/learner/lab/input-and-output/doubler <<'RS'
use std::io;

// doubles every whole number on standard input, one per line, and skips the lines that are not
fn main() -> io::Result<()> {
    for line in io::stdin().lines() {
        let line = line?;
        let text = line.trim();
        match text.parse::<i64>() {
            Ok(number) => println!("{}", number * 2),
            Err(_) => println!("skipping {text:?}: not a whole number"),
        }
    }
    Ok(())
}
RS
