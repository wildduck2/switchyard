# the when-recursion-goes-wrong lesson's packages in /home/learner/lab/recursion: a program, and two
# libraries whose functions the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/recursion/rocket <<'RS'
fn countdown(seconds: u32) {
    println!("{seconds}...");
    countdown(seconds - 1);
}

fn main() {
    countdown(3);
    println!("Liftoff!");
}
RS
lib /home/learner/lab/recursion/tournament
[ -e /home/learner/lab/recursion/tournament/src/lib.rs ] || cat > /home/learner/lab/recursion/tournament/src/lib.rs <<'RS'
/// How many rounds a knockout tournament of this many players needs. Each round pairs the players
/// up and the winners go on; with an odd number, one player sits the round out and goes on too. A
/// tournament of 1 player, or of none, needs no rounds.
pub fn rounds(players: u32) -> u32 {
    if players == 1 {
        0
    } else {
        1 + rounds((players + 1) / 2)
    }
}
RS
lib /home/learner/lab/recursion/step_log
[ -e /home/learner/lab/recursion/step_log/src/lib.rs ] || cat > /home/learner/lab/recursion/step_log/src/lib.rs <<'RS'
/// The steps in a log of readings, added up. A fitness band writes one reading a minute, so a log
/// of two years holds more than a million of them.
pub fn total_steps(readings: &[u64]) -> u64 {
    if readings.is_empty() {
        0
    } else {
        readings[0] + total_steps(&readings[1..])
    }
}
RS
