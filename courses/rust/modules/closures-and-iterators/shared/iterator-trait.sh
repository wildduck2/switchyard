# the iterator-trait lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/collatz/src/lib.rs ]; then
  lib /home/learner/lab/crates/collatz
  cat > /home/learner/lab/crates/collatz/src/lib.rs <<'RS'
/// The Collatz sequence from a number: each number is followed by its half if it's even, or by
/// three times it plus one if it's odd, and the sequence ends at the first 1.
pub struct Collatz {
    upcoming: Option<u64>,
}

/// The Collatz sequence that starts at `start`. Starting at 0 gives nothing.
pub fn collatz(start: u64) -> Collatz {
    Collatz {
        upcoming: if start == 0 { None } else { Some(start) },
    }
}

impl Iterator for Collatz {
    fn next(&mut self) -> Option<u64> {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/runs/src/lib.rs ]; then
  lib /home/learner/lab/crates/runs
  cat > /home/learner/lab/crates/runs/src/lib.rs <<'RS'
/// The runs of one character repeated in a text, in order: `"aaabcc"` gives `"aaa"`, `"b"` and
/// `"cc"`.
pub struct Runs<'a> {
    rest: &'a str,
}

/// The runs of `text`.
pub fn runs(text: &str) -> Runs<'_> {
    Runs { rest: text }
}

impl<'a> Iterator for Runs<'a> {
    type Item = &str;

    fn next(&mut self) -> Option<Self::Item> {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/roster/src/lib.rs ]; then
  lib /home/learner/lab/crates/roster
  cat > /home/learner/lab/crates/roster/src/lib.rs <<'RS'
/// A player and their score.
pub struct Player {
    pub name: String,
    pub score: u32,
}

/// The total of the players' scores.
pub fn total(players: &[Player]) -> u32 {
    let mut sum = 0;
    for p in players.into_iter() {
        sum += p.score;
    }
    sum
}

/// Adds `bonus` to every player's score, up to at most 100.
pub fn add_bonus(players: &mut [Player], bonus: u32) {
    for p in players.iter() {
        p.score = (p.score + bonus).min(100);
    }
}

/// The players scoring at least `min`, in order, taken out of `players`.
pub fn keep_at_least(players: Vec<Player>, min: u32) -> Vec<Player> {
    let mut kept = Vec::new();
    for p in players.iter() {
        if p.score >= min {
            kept.push(p);
        }
    }
    kept
}
RS
fi
