# the slices lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/words <<'RS'
fn first_word(s: &String) -> &str {
    let bytes = s.as_bytes();

    for (i, &item) in bytes.iter().enumerate() {
        if item == b' ' {
            return &s[0..i];
        }
    }

    &s[..]
}

fn main() {
    let owned = String::from("hello world");
    println!("{}", first_word(&owned));
    println!("{}", first_word("good morning"));
}
RS
mk /home/learner/lab/own/totals <<'RS'
fn total(values: &Vec<i32>) -> i32 {
    let mut sum = 0;
    for v in values {
        sum += v;
    }
    sum
}

fn main() {
    let scores = vec![3, 4, 5];
    println!("all {}", total(&scores));
    println!("last two {}", total(&scores[1..]));
    println!("array {}", total(&[7, 8]));
}
RS
mk /home/learner/lab/own/preview <<'RS'
fn preview(s: &str, max: usize) -> &str {
    &s[..max]
}

fn main() {
    println!("[{}]", preview("hello world", 5));
    println!("[{}]", preview("Café crème", 4));
    println!("[{}]", preview("naïve", 3));
    println!("[{}]", preview("hi", 10));
}
RS
