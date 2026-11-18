# the exam's practical programs, one package each in /home/learner/lab/testing/exam
@include mk.sh
mk /home/learner/lab/testing/exam/cinema <<'RS'
// a cinema ticket: children under 12 pay 500 cents, people 65 and over pay 600, everyone else
// 900; on a Tuesday every ticket costs 100 cents less
fn ticket_price(age: u32, tuesday: bool) -> u32 {
    let price = if age < 12 {
        500
    } else if age >= 65 {
        600
    } else {
        900
    };
    if tuesday { price - 100 } else { price }
}

fn main() {
    println!("an adult on a Friday: {} cents", ticket_price(30, false));
    println!("a child on a Tuesday: {} cents", ticket_price(8, true));
}
RS
mk /home/learner/lab/testing/exam/word_count <<'RS'
// how many words a text has; words are separated by spaces, tabs or line breaks
fn word_count(text: &str) -> usize {
    todo!()
}

fn main() {
    println!("{}", word_count("the quick brown fox"));
}

#[test]
fn an_empty_text_has_no_words() {
    assert_eq!(word_count(""), 0);
}

#[test]
fn one_word() {
    assert_eq!(word_count("hello"), 1);
}

#[test]
fn words_are_separated_by_spaces() {
    assert_eq!(word_count("the quick brown fox"), 4);
}

#[test]
fn extra_spaces_do_not_make_extra_words() {
    assert_eq!(word_count("  spaced   out  "), 2);
}

#[test]
fn a_line_break_separates_words_too() {
    assert_eq!(word_count("first line\nsecond line"), 4);
}

#[test]
fn only_spaces_is_no_words() {
    assert_eq!(word_count("    "), 0);
}
RS
mk /home/learner/lab/testing/exam/percent <<'RS'
// what percent `part` is of `whole`, rounded down; a whole of 0, or a part bigger than the
// whole, is a mistake in the program that asks
fn percent(part: u32, whole: u32) -> u32 {
    if whole == 0 {
        panic!("the whole cannot be 0");
    }
    if part > whole {
        panic!("the part ({}) is more than the whole ({})", part, whole);
    }
    part * 100 / whole
}

fn main() {
    println!("{}% of the files are copied", percent(3, 8));
}
RS
