# the exam's practical packages, one each in /home/learner/lab/input-and-output/exam
@include mk.sh
mk /home/learner/lab/input-and-output/exam/tally <<'RS'
use std::collections::BTreeMap;

// adds up a month's spending by category; each line is a category and a whole amount in euros
fn main() {
    let text = "food 12\nrent 450\nfood 30\n";

    let mut totals: BTreeMap<String, u32> = BTreeMap::new();
    for line in text.lines() {
        let words: Vec<&str> = line.split_whitespace().collect();
        if words.len() != 2 {
            continue;
        }
        let Ok(amount) = words[1].parse::<u32>() else {
            continue;
        };
        *totals.entry(words[0].to_string()).or_insert(0) += amount;
    }

    for (category, total) in &totals {
        println!("{category}: {total}");
    }
}
RS
cd /home/learner/lab/input-and-output/exam/tally
[ -e march.txt ] || printf 'food 12\nrent 450\n\nfood 30\nbus 2\nfood 8\n' > march.txt
mk /home/learner/lab/input-and-output/exam/journal <<'RS'
use std::env;

// a journal kept in journal.txt in the working directory:
//   journal add TEXT   adds TEXT as a new entry at the end
//   journal list       prints every entry, numbered from 1
fn main() {
    let args: Vec<String> = env::args().collect();
    todo!("add to the journal or list it: {args:?}")
}
RS
