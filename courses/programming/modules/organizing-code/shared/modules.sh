# the modules lesson's packages in /home/learner/lab/organizing-code: a program whose module hides too
# much, and a library whose module the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/organizing-code/report_card <<'RS'
mod grades {
    fn average(scores: &[u32]) -> u32 {
        total(scores) / scores.len() as u32
    }

    fn letter(score: u32) -> char {
        if score >= 90 {
            'A'
        } else if score >= 80 {
            'B'
        } else if score >= 70 {
            'C'
        } else {
            'F'
        }
    }

    fn total(scores: &[u32]) -> u32 {
        let mut sum = 0;
        for score in scores {
            sum += score;
        }
        sum
    }
}

fn main() {
    let scores = [72, 88, 95, 81];
    let mean = grades::average(&scores);
    println!("average {mean}, grade {}", grades::letter(mean));
}
RS
lib /home/learner/lab/organizing-code/bus_pass
[ -e /home/learner/lab/organizing-code/bus_pass/src/lib.rs ] || cat > /home/learner/lab/organizing-code/bus_pass/src/lib.rs <<'RS'
mod transit {
    /// A bus pass with a number of rides left on it.
    pub struct BusPass {
        rides: u32,
    }

    impl BusPass {
        /// A new pass with `rides` rides on it.
        pub fn new(rides: u32) -> BusPass {
            todo!()
        }

        /// How many rides are left.
        pub fn rides_left(&self) -> u32 {
            todo!()
        }

        /// Uses one ride and returns true, or returns false when none are left.
        pub fn ride(&mut self) -> bool {
            todo!()
        }

        /// Adds `rides` more rides to the pass.
        pub fn top_up(&mut self, rides: u32) {
            todo!()
        }
    }
}
RS
