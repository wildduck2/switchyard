# the option lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/position <<'RS'
fn position(words: &[&str], target: &str) -> i32 {
    for (i, word) in words.iter().enumerate() {
        if *word == target {
            return i as i32;
        }
    }
    -1
}

fn main() {
    let words = ["red", "green", "blue"];
    println!("{:?}", position(&words, "green"));
    println!("{:?}", position(&words, "pink"));
}
RS
mk /home/learner/lab/variants/profile <<'RS'
struct Profile {
    name: Option<String>,
    port: Option<u16>,
}

impl Profile {
    fn display_name(&self) -> String {
        self.name
            .map(|n| n.to_uppercase())
            .unwrap_or(String::from("ANONYMOUS"))
    }

    fn port(&self) -> u16 {
        self.port.unwrap()
    }
}

fn main() {
    let full = Profile {
        name: Some(String::from("ada")),
        port: Some(9000),
    };
    let blank = Profile {
        name: None,
        port: None,
    };
    for p in [&full, &blank] {
        println!("{} on {}", p.display_name(), p.port());
    }
}
RS
mk /home/learner/lab/variants/initials <<'RS'
fn initials(full: &str) -> Option<String> {
    let first = full.split_whitespace().next().unwrap();
    let last = full.split_whitespace().last().unwrap();
    let a = first.chars().next().unwrap();
    let b = last.chars().next().unwrap();
    Some(format!("{a}{b}"))
}

fn main() {
    for name in ["Ada Lovelace", "Grace Brewster Hopper", "Cher", "", "   "] {
        println!("{name:?} -> {:?}", initials(name));
    }
}
RS
