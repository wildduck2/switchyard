# the references-and-borrowing lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/measure <<'RS'
fn main() {
    let text = String::from("the quick brown fox");
    let words = count_words(text);
    println!("'{text}' has {words} words");
}

fn count_words(text: String) -> usize {
    text.split_whitespace().count()
}
RS
mk /home/learner/lab/own/excite <<'RS'
fn excite(s: &String) {
    s.push_str("!");
}

fn main() {
    let s = String::from("hello");
    excite(&s);
    excite(&s);
    println!("{s}");
}
RS
mk /home/learner/lab/own/scores <<'RS'
fn main() {
    let mut scores = vec![70, 85, 90];
    let best = &scores[2];
    scores.push(100);
    println!("best before: {best}, now {} scores", scores.len());
}
RS
mk /home/learner/lab/own/tally <<'RS'
fn main() {
    let mut total = 0;
    let first = &mut total;
    let second = &mut total;
    *first += 10;
    *second += 5;
    println!("total {total}");
}
RS
