# the reading-files lesson's programs and the files they read, in /home/learner/lab/input-and-output
@include mk.sh
mk /home/learner/lab/input-and-output/temps <<'RS'
use std::env;
use std::fs;

// prints the highest and lowest temperature in a thermometer log, one reading per line
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: temps FILE");
        return;
    }
    let text = fs::read_to_string(&args[1]).unwrap();

    let mut count = 0;
    let mut highest = i32::MIN;
    let mut lowest = i32::MAX;
    for line in text.lines() {
        let Ok(degrees) = line.trim().parse::<i32>() else {
            continue;
        };
        count += 1;
        if degrees > highest {
            highest = degrees;
        }
        if degrees < lowest {
            lowest = degrees;
        }
    }

    println!("{count} readings, highest {highest}, lowest {lowest}");
}
RS
cd /home/learner/lab/input-and-output/temps
[ -e week.txt ] || printf '14\n17\n-3\n19\n\n16\n' > week.txt
[ -e empty.txt ] || : > empty.txt
mk /home/learner/lab/input-and-output/find_word <<'RS'
use std::env;

// prints each line of FILE that contains WORD, with its line number: `find_word Dahl books.txt`
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 3 {
        println!("usage: find_word WORD FILE");
        return;
    }
    let word = &args[1];
    let name = &args[2];
    todo!("open {name} and print its lines that contain {word:?}")
}
RS
cd /home/learner/lab/input-and-output/find_word
[ -e books.txt ] || printf 'The Hobbit, J. R. R. Tolkien\nMatilda, Roald Dahl\nThe BFG, Roald Dahl\nSmall Gods, Terry Pratchett\nMort, Terry Pratchett\n' > books.txt
