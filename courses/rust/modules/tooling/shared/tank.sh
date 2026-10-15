# tank DIR: makes DIR the exam's tank program, src/main.rs and events.txt, unless it has a Cargo.toml
tank() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  printf '[package]\nname = "exam_tank"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/Cargo.toml"
  tank_events > "$1/events.txt"
  cat > "$1/src/main.rs" <<'RS'
use std::fs;

/// One line of `events.txt`: its number, and the litres it adds or takes.
struct Event {
    line: u32,
    litres: u32,
}

/// Pours the event's litres into the tank.
fn fill(level: u32, event: &Event) -> u32 {
    level + event.litres
}

/// Takes the event's litres out of the tank, down to empty and no further.
fn draw(level: u32, event: &Event) -> u32 {
    level.saturating_sub(event.litres)
}

fn main() {
    let text = fs::read_to_string("events.txt").expect("events.txt is missing");
    let mut level: u32 = 500;
    let mut dry = 0;
    for (i, row) in text.lines().enumerate() {
        let (kind, litres) = row.split_once(' ').expect("an event is a kind and litres");
        let event = Event {
            line: i as u32 + 1,
            litres: litres.parse().expect("litres are a whole number"),
        };
        level = match kind {
            "fill" => fill(level, &event),
            "draw" => draw(level, &event),
            _ => panic!("line {}: unknown event {kind}", event.line),
        };
        if level == 0 {
            dry += 1;
        }
    }
    println!("level: {level}, dry {dry} times");
}
RS
}

# tank_events: the 200 lines of events.txt, the same every time
tank_events() {
  awk 'BEGIN { s = 7; for (i = 1; i <= 200; i++) { s = (s * 1103 + 12345) % 65536; n = 5 + s % 180; if (s % 5 < 2) print "fill", n; else print "draw", n } }'
}
