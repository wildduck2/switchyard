# the Characters as numbers lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/digit_values <<'RS'
fn main() {
    // what each digit character is worth, for adding up the digits of a code
    for digit in '0'..='9' {
        let value = digit as u32;
        println!("{digit} is worth {value}");
    }
}
RS
mk /home/learner/lab/how-computers-store-data/caesar <<'RS'
fn main() {
    show('A', 3);
    show('X', 3);
    show('Z', 1);
    show('M', 13);
    show('H', 0);
}

fn show(letter: char, by: u8) {
    println!("{letter} shifted by {by} is {}", shift(letter, by));
}

// moves a capital letter `by` places along the alphabet, going round from Z back to A
fn shift(letter: char, by: u8) -> char {
    todo!()
}
RS
mk /home/learner/lab/how-computers-store-data/upper <<'RS'
fn main() {
    show('a');
    show('q');
    show('z');
    show('Q');
    show('7');
    show('é');
}

fn show(c: char) {
    println!("{c} -> {}", to_upper(c));
}

// the capital of a small letter from a to z; any other character comes back as it is
fn to_upper(c: char) -> char {
    todo!()
}
RS
