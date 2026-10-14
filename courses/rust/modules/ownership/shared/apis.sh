# the ownership-in-apis lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/enroll <<'RS'
fn enroll(roster: &mut Vec<String>, name: &str) {
    roster.push(name.to_string());
}

fn main() {
    let mut roster = Vec::new();
    for n in ["Ada", "Grace"] {
        let name = n.to_string();
        let before = name.as_ptr();
        enroll(&mut roster, &name);
        let last = roster.len() - 1;
        let kept = roster[last].as_ptr() == before;
        println!("{} kept its buffer: {kept}", roster[last]);
    }
}
RS
mk /home/learner/lab/own/checksum <<'RS'
fn checksum(data: Vec<u8>) -> u32 {
    let mut sum = 0;
    for b in data {
        sum += b as u32;
    }
    sum
}

fn main() {
    let word = String::from("hey");
    let sum = checksum(word.into_bytes());
    println!("{word}: {sum}");
}
RS
mk /home/learner/lab/own/logbook <<'RS'
fn append(mut log: String, line: &str) {
    log.push_str(line);
    log.push('\n');
}

fn main() {
    let log = String::new();
    append(log, "start");
    append(log, "stop");
    print!("{log}");
}
RS
