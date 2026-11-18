# the a-small-tool lesson's word counter and two files to count, in /home/learner/lab/input-and-output/wordcount
@include mk.sh
mk /home/learner/lab/input-and-output/wordcount <<'RS'
use std::io;

// what wordcount counts in one text
#[derive(Debug, PartialEq)]
struct Counts {
    lines: usize,
    words: usize,
    chars: usize,
}

// counts the lines, words and characters of `text`: a word is a run of characters between
// whitespace, and every char counts as a character, line breaks too
fn count(text: &str) -> Counts {
    todo!("count the lines, words and characters of {text:?}")
}

// wordcount [FILE]...: for now it counts what comes in on standard input
fn main() -> io::Result<()> {
    let text = io::read_to_string(io::stdin())?;
    let counts = count(&text);
    println!("{} {} {}", counts.lines, counts.words, counts.chars);
    Ok(())
}

#[test]
fn two_lines() {
    let expected = Counts { lines: 2, words: 6, chars: 23 };
    assert_eq!(count("the cat sat\non the mat\n"), expected);
}

#[test]
fn nothing_at_all() {
    let expected = Counts { lines: 0, words: 0, chars: 0 };
    assert_eq!(count(""), expected);
}

#[test]
fn spaces_and_tabs() {
    let expected = Counts { lines: 2, words: 3, chars: 21 };
    assert_eq!(count("  lots   of\tspace  \n\n"), expected);
}

#[test]
fn accents_are_one_character() {
    let expected = Counts { lines: 1, words: 3, chars: 13 };
    assert_eq!(count("café au lait\n"), expected);
}
RS
cd /home/learner/lab/input-and-output/wordcount
[ -e cat.txt ] || printf 'the cat sat\non the mat\n' > cat.txt
[ -e books.txt ] || printf 'Matilda, Roald Dahl\nThe BFG, Roald Dahl\nMort, Terry Pratchett\n' > books.txt
