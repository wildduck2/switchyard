# the modules-in-files lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
if [ ! -e /home/learner/lab/crates/zoo/Cargo.toml ]; then
  mk /home/learner/lab/crates/zoo <<'RS'
fn main() {
    for stop in zoo::tour() {
        println!("see the {stop}");
    }
}
RS
  cat > /home/learner/lab/crates/zoo/src/lib.rs <<'RS'
mod animals {
    pub mod mammals {
        pub fn list() -> Vec<&'static str> {
            vec!["otter", "lynx"]
        }
    }

    pub mod birds {
        pub fn list() -> Vec<&'static str> {
            vec!["heron"]
        }
    }
}

pub fn tour() -> Vec<&'static str> {
    let mut stops = animals::mammals::list();
    stops.extend(animals::birds::list());
    stops
}
RS
fi
if [ ! -e /home/learner/lab/crates/weather/Cargo.toml ]; then
  mk /home/learner/lab/crates/weather <<'RS'
fn main() {
    println!("{}", weather::report());
}
RS
  cat > /home/learner/lab/crates/weather/src/lib.rs <<'RS'
mod forecast;
pub mod sensors;

pub fn report() -> String {
    let temperature = sensors::thermometer::reading();
    format!("{temperature}, {}", forecast::outlook())
}
RS
  cat > /home/learner/lab/crates/weather/src/forcast.rs <<'RS'
pub fn outlook() -> &'static str {
    "rain later"
}
RS
  cat > /home/learner/lab/crates/weather/src/sensors.rs <<'RS'
pub mod thermometer;
RS
  cat > /home/learner/lab/crates/weather/src/thermometer.rs <<'RS'
pub fn reading() -> &'static str {
    "14 C"
}
RS
fi
if [ ! -e /home/learner/lab/crates/notes/Cargo.toml ]; then
  mk /home/learner/lab/crates/notes <<'RS'
mod parser;

fn main() {
    let note = parser::parse("  buy milk #home #errands ");
    println!("{:?}", parser::tags(&note));
    println!("{} tags", notes::count_tags(&note));
}
RS
  cat > /home/learner/lab/crates/notes/src/lib.rs <<'RS'
pub mod parser;

pub fn count_tags(note: &parser::Note) -> usize {
    parser::tags(note).len()
}
RS
  cat > /home/learner/lab/crates/notes/src/parser.rs <<'RS'
pub struct Note {
    pub text: String,
}

pub fn parse(line: &str) -> Note {
    Note {
        text: line.trim().to_string(),
    }
}

pub fn tags(note: &Note) -> Vec<&str> {
    note.text
        .split_whitespace()
        .filter(|word| word.starts_with('#'))
        .collect()
}
RS
fi
