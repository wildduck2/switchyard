# the reading-the-keyboard lesson's programs, one package each in /home/learner/lab/input-and-output
@include mk.sh
mk /home/learner/lab/input-and-output/greeting <<'RS'
use std::io;

// asks for a name and greets the person by it
fn main() {
    println!("What is your name?");
    let mut name = String::new();
    io::stdin().read_line(&mut name).expect("could not read a line");
    println!("Hello, {name}!");
}
RS
mk /home/learner/lab/input-and-output/votes <<'RS'
use std::collections::BTreeMap;
use std::io;

// counts the votes for the class trip, one place per line, and prints each place's total
fn main() -> io::Result<()> {
    let mut votes: BTreeMap<String, u32> = BTreeMap::new();

    let mut line = String::new();
    io::stdin().read_line(&mut line)?;
    let place = line.trim();
    *votes.entry(place.to_string()).or_insert(0) += 1;

    for (place, count) in &votes {
        println!("{place}: {count}");
    }
    Ok(())
}
RS
