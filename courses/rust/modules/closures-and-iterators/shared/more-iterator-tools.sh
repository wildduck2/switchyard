# the more-iterator-tools lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/tiles/src/lib.rs ]; then
  lib /home/learner/lab/crates/tiles
  cat > /home/learner/lab/crates/tiles/src/lib.rs <<'RS'
/// The tiles of a floor `width` tiles wide and `height` tiles deep, as `(x, y)`, row by row:
/// `(0, 0)`, `(1, 0)`, and so on to `(width - 1, height - 1)`.
pub struct Tiles {
    width: u32,
    /// the number of the next tile from the front, counting row by row from 0
    front: u32,
    /// one more than the number of the next tile from the back
    back: u32,
}

impl Tiles {
    pub fn new(width: u32, height: u32) -> Tiles {
        Tiles {
            width,
            front: 0,
            back: width * height,
        }
    }

    /// The tile numbered `i`, counting row by row from 0
    fn tile(&self, i: u32) -> (u32, u32) {
        (i % self.width, i / self.width)
    }
}

impl Iterator for Tiles {
    type Item = (u32, u32);

    fn next(&mut self) -> Option<(u32, u32)> {
        if self.front < self.back {
            self.front += 1;
            Some(self.tile(self.front - 1))
        } else {
            None
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/banner/src/lib.rs ]; then
  lib /home/learner/lab/crates/banner
  cat > /home/learner/lab/crates/banner/src/lib.rs <<'RS'
use std::iter;

/// `lines` in a frame: a border, then each line between `| ` and ` |`, padded with spaces to the
/// longest line's length, then the border again. The border is a `+`, a `-` for each column
/// between the two `|`s, and a `+`.
pub fn framed(lines: &[&str]) -> Vec<String> {
    todo!()
}

/// `n`, then each number half the one before, rounded down, down to 1: `20` gives
/// `[20, 10, 5, 2, 1]`. `0` gives none.
pub fn halvings(n: u32) -> Vec<u32> {
    todo!()
}

/// The words of `text`, separated by whitespace, in lines of at most `width` characters, with one
/// space between the words on a line. A word longer than `width` gets a line of its own.
pub fn wrap(text: &str, width: usize) -> impl Iterator<Item = String> {
    iter::from_fn(|| todo!())
}
RS
fi
if [ ! -e /home/learner/lab/crates/trail/src/lib.rs ]; then
  lib /home/learner/lab/crates/trail
  cat > /home/learner/lab/crates/trail/src/lib.rs <<'RS'
/// A hiking trail: its stops, in order.
pub struct Trail {
    stops: Vec<String>,
}

impl Trail {
    /// The stops, in order.
    pub fn iter(&self) -> std::slice::Iter<'_, String> {
        self.stops.iter()
    }
}
RS
fi
