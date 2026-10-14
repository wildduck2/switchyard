# tour: makes /home/learner/lab/crates_tour as the add-crates task leaves it, serde with derive and
# serde_json and the program that uses them, unless the package is already there
tour() {
  [ -e /home/learner/lab/crates_tour/Cargo.toml ] && return 0
  mkdir -p /home/learner/lab && cd /home/learner/lab && cargo new -q crates_tour && cd crates_tour || return 1
  cat >> Cargo.toml <<'TOML'
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.152"
TOML
  cat > src/main.rs <<'RS'
use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, Debug)]
struct Lesson {
    title: String,
    minutes: u32,
}

fn main() {
    let lesson = Lesson {
        title: String::from("Docs and dependencies"),
        minutes: 45,
    };

    let json = serde_json::to_string(&lesson).expect("Failed to write JSON");
    println!("{json}");

    let back: Lesson = serde_json::from_str(&json).expect("Failed to read JSON");
    println!("{back:?}");
}
RS
  cargo generate-lockfile --offline -q
}
