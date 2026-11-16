# the writing-files lesson's programs, one package each in /home/learner/lab/input-and-output
@include mk.sh
mk /home/learner/lab/input-and-output/shopping_list <<'RS'
use std::env;
use std::fs::File;
use std::io::Write;

// adds ITEM as a new line at the end of the shopping list in FILE: `shopping_list list.txt milk`
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 3 {
        println!("usage: shopping_list FILE ITEM");
        return;
    }
    let name = &args[1];
    let item = &args[2];
    let mut file = match File::create(name) {
        Ok(file) => file,
        Err(error) => {
            println!("cannot add to {name}: {error}");
            return;
        }
    };
    match writeln!(file, "{item}") {
        Ok(()) => println!("added {item}"),
        Err(error) => println!("cannot add to {name}: {error}"),
    }
}
RS
mk /home/learner/lab/input-and-output/report <<'RS'
use std::env;
use std::fs;
use std::io;

// writes each of `lines` as a line of the file at `path`, replacing what the file held
fn write_report(path: &str, lines: &[String]) -> io::Result<()> {
    todo!("write {} lines to {path}", lines.len())
}

// reads a class's grades, one "name grade" per line, and writes a report: each student with
// pass (50 or more) or fail, then the average
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 3 {
        println!("usage: report GRADES REPORT");
        return;
    }
    let text = match fs::read_to_string(&args[1]) {
        Ok(text) => text,
        Err(error) => {
            println!("cannot read {}: {error}", args[1]);
            return;
        }
    };

    let mut lines: Vec<String> = Vec::new();
    let mut total = 0;
    for line in text.lines() {
        let words: Vec<&str> = line.split_whitespace().collect();
        if words.len() != 2 {
            continue;
        }
        let Ok(grade) = words[1].parse::<u32>() else {
            continue;
        };
        let result = if grade >= 50 { "pass" } else { "fail" };
        lines.push(format!("{}: {grade}, {result}", words[0]));
        total += grade;
    }
    if !lines.is_empty() {
        let average = total as f64 / lines.len() as f64;
        lines.push(format!("average: {average:.1}"));
    }

    match write_report(&args[2], &lines) {
        Ok(()) => println!("wrote {} lines to {}", lines.len(), args[2]),
        Err(error) => println!("cannot write {}: {error}", args[2]),
    }
}
RS
cd /home/learner/lab/input-and-output/report
[ -e grades.txt ] || printf 'Ana 72\nBo 45\nKofi 88\nLin 50\n' > grades.txt
