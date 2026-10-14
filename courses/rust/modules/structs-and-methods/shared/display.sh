# the formatting-and-display lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/screen <<'RS'
struct Size {
    width: u32,
    height: u32,
}

fn main() {
    let screen = Size {
        width: 1920,
        height: 1080,
    };
    println!("screen {screen}");
    let label = screen.to_string();
    println!("{label} has {} characters", label.len());
}
RS
mk /home/learner/lab/records/scores <<'RS'
fn table(rows: &[(&str, f64)]) -> String {
    let mut out = String::new();
    writeln!(out, "name score").unwrap();
    for (name, score) in rows {
        writeln!(out, "{name} {score}").unwrap();
    }
    out
}

fn main() {
    let rows = [("ada", 92.5), ("grace", 87.0), ("linus", 9.0)];
    print!("{}", table(&rows));
}
RS
mk /home/learner/lab/records/tag <<'RS'
use std::fmt;

struct Tag {
    name: String,
}

impl fmt::Display for Tag {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "#{}", self.name)
    }
}

fn main() {
    let tag = Tag {
        name: String::from("rust"),
    };
    println!("[{tag:>8}]");
    println!("[{tag:<8}]");
    println!("[{tag:^8}]");
}
RS
