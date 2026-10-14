# the panic lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
@include mk.sh
if [ ! -e /home/learner/lab/crates/grid/src/lib.rs ]; then
  lib /home/learner/lab/crates/grid
  cat > /home/learner/lab/crates/grid/src/lib.rs <<'RS'
/// A grid of cells, `width` cells across and `height` cells down. Cells are numbered from 0,
/// row by row: in a 3x2 grid, cells 0 to 2 are the top row and cell 4 is in column 1 of row 1.
pub struct Grid {
    width: u32,
    height: u32,
}

impl Grid {
    /// A grid `width` cells across and `height` cells down.
    ///
    /// # Panics
    ///
    /// When `width` or `height` is 0.
    pub fn new(width: u32, height: u32) -> Grid {
        Grid { width, height }
    }

    /// How many cells the grid has.
    pub fn cells(&self) -> u32 {
        self.width * self.height
    }

    /// The column and row of cell `index`, both counted from 0.
    ///
    /// # Panics
    ///
    /// When the grid has no cell `index`.
    pub fn position(&self, index: u32) -> (u32, u32) {
        (index % self.width, index / self.width)
    }
}
RS
fi
mk /home/learner/lab/crates/teams <<'RS'
fn main() {
    let games = [
        ("Red", 12),
        ("Blue", 7),
        ("Red", 9),
        ("Green", 15),
        ("Blue", 11),
        ("Green", 6),
    ];
    for team in ["red", "blue", "green"] {
        println!("{team}: {}", team_average(&games, team));
    }
}

/// The average score of `team` in `games`, whatever the case of the team's name.
fn team_average(games: &[(&str, u32)], team: &str) -> u32 {
    let mut scores = Vec::new();
    for (name, score) in games {
        if *name == team {
            scores.push(*score);
        }
    }
    average(&scores)
}

/// The average of `scores`, rounded down.
///
/// # Panics
///
/// When `scores` is empty.
fn average(scores: &[u32]) -> u32 {
    let mut sum = 0;
    for score in scores {
        sum += score;
    }
    sum / scores.len() as u32
}
RS
mk /home/learner/lab/crates/relay <<'RS'
struct Connection(&'static str);

impl Drop for Connection {
    fn drop(&mut self) {
        println!("closing {}", self.0);
    }
}

fn main() {
    let _upstream = Connection("upstream");
    panic!("the relay lost its upstream");
}
RS
